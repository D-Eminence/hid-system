import { Injectable, Logger } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { DomainProblem } from '../../common/problem';
import type { HidRequest } from '../../common/request-context';
import { IdentityApiService } from '../../integrations/identity-api.service';
import { LabApiService } from '../../integrations/lab-api.service';
import { AuditService } from '../../audit/audit.service';
import { allergiesForChat } from '../allergies/allergy-reader';
import { chartRecordSql, linkedRecordIds, mergedReadDetails } from '../shared/patient-record-ids';
import { STAFF_EVIDENCE_QUERY } from './patient-evidence.query';
import { PatientAttachmentTextService, attachmentTextQuery } from './patient-attachment-text.service';
import { DOCUMENTS_UNAVAILABLE, LAB_UNAVAILABLE, MERGED_DOCUMENTS_NOT_READ, PERMISSIONS_LIMITED, evidence, evidenceKey,
  originLabel, type Evidence, type EvidenceBinding, type EvidenceSnapshot, type SourceKind } from './patient-evidence.types';
import type { AttachmentAccess } from './chat-access';
import { allergiesCut, allergySources } from './staff-chat-allergies';
import { STAFF_SOURCE_PERMISSIONS, type StaffChatScope } from './staff-chat-scope.service';

// RLS retains facility/consent filtering; the source permission filter ($4) is
// applied inside SQL before any evidence content can leave the database
// operation. The staff chat gets no patient-chat policy: it keeps refuted
// diagnoses with their notes, request reasons, the correction reason, cancelled
// items (labelled by their status), restricted documents, file names, and the
// patient's name and date of birth.
export { STAFF_EVIDENCE_QUERY };
/** The staff document query: staff extraction tables, completed visits, every classification. */
export const STAFF_ATTACHMENT_TEXT_QUERY = attachmentTextQuery('staff');

/** One patient per chat: any row for a different patient refuses the whole read. */
function denyOtherPatient(): never {
  throw new DomainProblem(403, 'CHAT_ACCESS_DENIED', 'This chat can only read the patient whose record is open');
}
function assertOnePatient(rows: readonly { patient_id?: unknown }[], patientId: string) {
  for (const row of rows) if (row.patient_id !== patientId) denyOtherPatient();
}
/**
 * ID-8b: the evidence query reads the chart's record ids, so a row may be of a
 * record merged into the open one (`recordIds`, the chart patient's and those
 * of the records linked to it, lower case); any other patient's row refuses
 * the whole read, as before.
 */
function assertChartRecords(rows: readonly { patient_id?: unknown }[], recordIds: ReadonlySet<string>) {
  for (const row of rows) {
    if (typeof row.patient_id !== 'string' || !recordIds.has(row.patient_id.toLowerCase())) denyOtherPatient();
  }
}

/** A client whose every returned row that names a patient must name the chat's one patient. */
function onePatientClient(client: PoolClient, patientId: string): PoolClient {
  return new Proxy(client, { get(target, key) {
    const value = Reflect.get(target, key, target);
    if (key !== 'query') return typeof value === 'function' ? value.bind(target) : value;
    return async (...args: unknown[]) => {
      const result = await (value as (...a: unknown[]) => Promise<{ rows?: unknown }>).apply(target, args);
      if (Array.isArray(result?.rows)) assertOnePatient((result.rows as Record<string, unknown>[]).filter(r => r && typeof r === 'object' && 'patient_id' in r), patientId);
      return result;
    };
  } });
}

/**
 * Identity and the laboratory ask for the access themselves. When it ended since this chat asked, they refuse (403), or
 * Identity no longer finds the patient for this member (404): that is the chat's own refusal, never "no such patient".
 * A refusal of our own service (its name or its token isn't accepted) is a fault of ours, and stays one: 403
 * WORKLOAD_..., 401 INVALID_WORKLOAD_IDENTITY or INTERNAL_SERVICE_AUTH_REQUIRED.
 */
const ownFault = (error: unknown): error is DomainProblem => error instanceof DomainProblem && [401, 403].includes(error.getStatus())
  && (error.code.startsWith('WORKLOAD_') || ['INVALID_WORKLOAD_IDENTITY', 'INTERNAL_SERVICE_AUTH_REQUIRED'].includes(error.code));
function refusedMeanwhile(error: unknown): never {
  if (error instanceof DomainProblem && [403, 404].includes(error.getStatus()) && !ownFault(error)) {
    throw new DomainProblem(403, 'CHAT_ACCESS_DENIED', 'Active staff membership and patient consent are required');
  }
  throw error;
}

@Injectable()
export class StaffEvidenceService {
  private readonly logger = new Logger(StaffEvidenceService.name);
  constructor(private readonly attachments: PatientAttachmentTextService, private readonly lab: LabApiService,
    private readonly audit: AuditService,private readonly identity:IdentityApiService) {}

  private documents(scope: StaffChatScope): AttachmentAccess {
    return { ...scope, query: STAFF_ATTACHMENT_TEXT_QUERY,
      // Every document row read for this chat must be for the chat's one patient. ID-8b: documents and
      // imported files are read for the chart patient alone (MERGED_DOCUMENTS_NOT_READ says so in coverage).
      transaction: (auth, correlationId, operation) => scope.transaction(auth, correlationId, client =>
        operation(onePatientClient(client, scope.patientId))),
      table: kind => {
        if (kind === 'attachment') return 'ehr.staff_attachment_extractions';
        if (kind === 'document') return 'ehr.staff_document_extractions';
        throw new Error('Unknown extraction kind');
      } };
  }
  bind(scope: StaffChatScope) {
    return {
      prepareDocuments: async (request: HidRequest, signal: AbortSignal): Promise<string[]> => {
        if (!scope.allows('document') || !scope.allows('attachment')) return [];
        try { await this.attachments.prepare(request, signal, this.documents(scope)); return []; }
        catch (error) {
          if (signal.aborted || (error instanceof DomainProblem && error.getStatus() < 500)) throw error;
          return [DOCUMENTS_UNAVAILABLE];
        }
      },
      snapshot: (request: HidRequest, signal?: AbortSignal, ids?: readonly string[]) => this.snapshot(scope, request, signal, ids),
      assertCurrent: async (request: HidRequest, bindings: readonly EvidenceBinding[]) => {
        const current = await this.snapshot(scope, request, undefined,
          bindings.filter(b => ['document', 'attachment'].includes(b.kind)).map(b => b.id));
        const map = new Map(current.records.map(r => [evidenceKey(r), r]));
        for (const b of bindings) {
          const r = map.get(evidenceKey(b));
          if (!r || r.version !== b.version || r.hash !== b.hash) {
            throw new DomainProblem(409, 'CHAT_SOURCES_CHANGED', 'The source records changed or became unavailable. Please ask again.');
          }
        }
        await scope.authorize(request);
      },
    };
  }
  async source(scope: StaffChatScope, request: HidRequest, kind: string, id: string) {
    if (!(kind in STAFF_SOURCE_PERMISSIONS) || !Object.hasOwn(STAFF_SOURCE_PERMISSIONS, kind)
      || !scope.allows(kind as SourceKind)) throw new DomainProblem(404, 'CHAT_SOURCE_UNAVAILABLE', 'This source is unavailable');
    const snapshot = await this.snapshot(scope, request, undefined, ['attachment', 'document'].includes(kind) ? [id] : []);
    const source = snapshot.records.find(r => r.kind === kind && r.id === id);
    if (!source) throw new DomainProblem(404, 'CHAT_SOURCE_UNAVAILABLE', 'This source is unavailable');
    await scope.authorize(request);
    return { ...source, originLabel: originLabel(source.origin, 'staff') };
  }
  private async snapshot(scope: StaffChatScope, request: HidRequest, signal?: AbortSignal, ids?: readonly string[]): Promise<EvidenceSnapshot> {
    const auth = await scope.authorize(request);
    if (auth.patientId !== scope.patientId) denyOtherPatient();
    const allowed = (Object.keys(STAFF_SOURCE_PERMISSIONS) as SourceKind[]).filter(kind => scope.allows(kind));
    const local = await scope.transaction(auth, request.correlationId, async client => {
      const records: Evidence[] = []; let kind = '', id = '', complete = false;
      // ID-8b: the records linked to the chart by a merge, whose rows the evidence query reads too.
      const linked = await linkedRecordIds(client, scope.patientId);
      const recordIds = new Set([scope.patientId, ...linked].map(value => value.toLowerCase()));
      const read: { patientId: string }[] = [];
      for (let page = 0; page < 10; page++) {
        signal?.throwIfAborted();
        const rows = (await client.query(chartRecordSql(client, STAFF_EVIDENCE_QUERY),
          [scope.patientId, kind, id, allowed])).rows;
        // Defence behind RLS and the $1 filter: a row for any patient outside the chart's records refuses the read.
        assertChartRecords(rows, recordIds);
        for (const r of rows.slice(0, 200)) {
          const fromMergedRecord = r.patient_id.toLowerCase() !== scope.patientId.toLowerCase();
          read.push({ patientId: r.patient_id });
          records.push(evidence({ kind: r.kind, id: r.id, version: r.version,
            title: r.title, recordedAt: r.recorded_at ? new Date(r.recorded_at).toISOString() : null,
            effectiveAt: r.effective_at ? new Date(r.effective_at).toISOString() : null,
            provenance: r.provenance, quality: r.quality, fields: r.fields, originHint: r.origin_hint, fromMergedRecord }));
        }
        if (rows.length <= 200) { complete = true; break; }
        kind = rows[199].kind; id = rows[199].id;
      }
      const recordCount = records.length;
      // The allergies saved in the chart, counted apart, in this same read: when they can't be read there is no answer, never one
      // without them.
      let allergies = {};
      if (scope.allows('allergy')) {
        signal?.throwIfAborted();
        const saved = await allergiesForChat(client, scope.patientId).catch(refusedMeanwhile);
        assertChartRecords(saved.recorded, recordIds);
        read.push(...saved.recorded.map(row => ({ patientId: row.patient_id })));
        const sources = allergySources(scope.patientId, scope.context.facilityId!, saved);
        records.push(...sources);
        complete &&= !sources.some(allergiesCut);
        allergies = { recordedAllergyCount: saved.recorded.length, patientReportedAllergies: saved.reported.text !== null };
      }
      await this.audit.recordWithClient(client, { ...this.auditScope(scope), correlationId: request.correlationId,
        action: 'ehr.staff.chat.evidence.read', resourceType: 'patient-evidence', outcome: 'success',
        details: { recordCount, complete, ...allergies, ...mergedReadDetails(read, scope.patientId) } });
      return { records, complete, linked: linked.length > 0 };
    });
    const unavailable: string[] = [];
    if (allowed.length < Object.keys(STAFF_SOURCE_PERMISSIONS).length) unavailable.push(PERMISSIONS_LIMITED);
    // ID-8b: documents and imported files are read for the chart patient alone, so with a record merged into this
    // one the answer cannot cover everything (coverage stays truthful).
    if (local.linked && scope.allows('attachment') && scope.allows('document')) unavailable.push(MERGED_DOCUMENTS_NOT_READ);
    if(scope.allows('profile')) {
      const profile=await this.identity.staffPatientProfile(scope.patientId,scope.context).catch(refusedMeanwhile);
      if(profile.patientId!==scope.patientId)throw new DomainProblem(403,'CHAT_ACCESS_DENIED','Patient profile authorization changed');
      local.records.push(evidence({kind:'profile',id:scope.patientId,version:String(profile.version),title:'Patient profile',
        recordedAt:null,effectiveAt:null,provenance:'Health ID patient profile',quality:'recorded',fields:{
          firstName:profile.firstName??null,lastName:profile.lastName??null,fullName:profile.fullName??null,
          dateOfBirth:profile.dateOfBirth??null,gender:profile.gender??null}}));
    }
    let labComplete = false;
    if (scope.allows('lab_result')) {
      try {
        let cursor: string | undefined; const cursors = new Set<string>();
        for (let page = 0; page < 10; page++) {
          signal?.throwIfAborted();
          const result = await this.lab.staffReleasedResults(scope.context, scope.patientId, cursor, signal);
          // ID-8b: lab-api reads the chart's record ids too and marks a merged record's result fromMergedRecord.
          local.records.push(...result.records.map(r => evidence({ kind: 'lab_result', ...r,
            provenance: 'Released laboratory result', quality: 'verified and released',
            fromMergedRecord: (r as { fromMergedRecord?: unknown }).fromMergedRecord === true })));
          if (!result.nextCursor) { labComplete = true; break; }
          if (cursors.has(result.nextCursor)) throw new Error('Repeated Lab cursor');
          cursors.add(result.nextCursor); cursor = result.nextCursor;
        }
      } catch (error) {
        // The turn's time is over, and the laboratory isn't what stopped it: the turn answers with its own code.
        signal?.throwIfAborted();
        // A 401 of the laboratory says nothing sure about the person: Identity is asked again below (scope.authorize), and
        // a sign-in that has ended gets its own answer there.
        if (ownFault(error)) this.logger.warn({ message: 'The laboratory service refused ehr-api itself', code: error.code, correlationId: request.correlationId });
        else if (error instanceof DomainProblem && error.getStatus() === 403) refusedMeanwhile(error);
        local.records = local.records.filter(r => r.kind !== 'lab_result');
        unavailable.push(LAB_UNAVAILABLE);
      }
    }
    const documents = scope.allows('attachment') && scope.allows('document')
      ? await this.attachments.read(request, signal, ids, this.documents(scope))
      : { records: [], pending: 0, complete: false };
    local.records.push(...documents.records);
    await scope.authorize(request);
    return { records: local.records, coverage: { complete: local.complete && labComplete && documents.complete
      && documents.pending === 0 && unavailable.length === 0, unavailable, pendingDocuments: documents.pending,
      recordCount: local.records.length, selectedCount: 0 } };
  }
  auditScope(scope: StaffChatScope) {
    return { actorType: 'staff' as const, actorSubject: scope.context.actor.subject,
      actorAccountId: scope.context.actor.accountId, actorMembershipId: scope.context.membershipId,
      facilityId: scope.context.facilityId, organizationId: scope.context.actor.facility?.organizationId,
      patientId: scope.patientId, purposeOfUse: 'direct-care' };
  }
}
