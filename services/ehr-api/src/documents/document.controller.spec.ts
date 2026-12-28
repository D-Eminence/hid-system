import { HTTP_CODE_METADATA, METHOD_METADATA, PATH_METADATA } from '@nestjs/common/constants';
import { RequestMethod } from '@nestjs/common';
import { AUDIT_ACTION, PUBLIC_ROUTE, REQUIRED_PERMISSIONS } from '../common/decorators';
import { createValidationPipe } from '../common/validation-pipe';
import { DocumentController } from './document.controller';
import { DocumentDownloadQueryDto } from './dto/document-download-query.dto';

// The scanner routes (0105) are authorized exactly as scan-events: public to the
// session guard, a workload JWT checked by Identity before the service runs.
describe('DocumentController: the scanner routes', () => {
  const routes = {
    recordScan: { method: RequestMethod.POST, path: 'scan-events', audit: 'ehr.document.scan-event.request', code: 202 },
    resolveScanTarget: { method: RequestMethod.POST, path: 'scan-targets/resolve',
      audit: 'ehr.document.scan-target.resolve.request', code: 200 },
    listScanTargets: { method: RequestMethod.GET, path: 'scan-targets', audit: 'ehr.document.scan-target.list.request',
      code: undefined },
  } as const;

  it.each(Object.entries(routes))('%s: route, public to the session guard, audited, no staff permission',
    (handler, expected) => {
      const method = (DocumentController.prototype as unknown as Record<string, object>)[handler] as object;
      expect(Reflect.getMetadata(PATH_METADATA, method)).toBe(expected.path);
      expect(Reflect.getMetadata(METHOD_METADATA, method)).toBe(expected.method);
      expect(Reflect.getMetadata(PUBLIC_ROUTE, method)).toBe(true);
      expect(Reflect.getMetadata(AUDIT_ACTION, method)).toBe(expected.audit);
      expect(Reflect.getMetadata(REQUIRED_PERMISSIONS, method)).toBeUndefined();
      expect(Reflect.getMetadata(HTTP_CODE_METADATA, method)).toBe(expected.code);
    });

  function controller() {
    const order: string[] = [];
    const actor = { subject: 'hid:staging:document-scanner', accountId: 'd0c5ca40-0105-4000-8000-000000000001' };
    const identity = { authorizeDocumentScanner: jest.fn(async () => { order.push('identity'); return actor; }) };
    const documents = {
      resolveScanTarget: jest.fn(async () => { order.push('resolve'); return { documentId: 'd' }; }),
      listScanTargets: jest.fn(async () => { order.push('list'); return { items: [] }; }),
    };
    const request = { header: (name: string) => (name === 'authorization' ? 'Bearer workload-jwt' : undefined),
      correlationId: 'gdmp-correlation-0001' };
    return { order, actor, identity, documents, request,
      instance: new DocumentController(documents as never, identity as never) };
  }

  it('checks the workload token with Identity before resolving', async () => {
    const { order, actor, identity, documents, request, instance } = controller();
    const input = { storageBucket: 'b', storageKey: 'k', objectVersionId: 'v' };
    await instance.resolveScanTarget(input, request as never);
    expect(identity.authorizeDocumentScanner).toHaveBeenCalledWith('Bearer workload-jwt', 'gdmp-correlation-0001');
    expect(documents.resolveScanTarget).toHaveBeenCalledWith(input, actor, 'gdmp-correlation-0001');
    expect(order).toEqual(['identity', 'resolve']);
  });

  it('checks the workload token with Identity before listing, and never lists when Identity refuses', async () => {
    const { order, identity, documents, request, instance } = controller();
    await instance.listScanTargets({ olderThanSeconds: 900, limit: 50 }, request as never);
    expect(order).toEqual(['identity', 'list']);
    identity.authorizeDocumentScanner.mockRejectedValueOnce(Object.assign(new Error('refused'), { status: 401 }));
    await expect(instance.listScanTargets({ olderThanSeconds: 0, limit: 1 }, request as never)).rejects.toThrow('refused');
    expect(documents.listScanTargets).toHaveBeenCalledTimes(1);
  });
});

describe('DocumentController.download: the optional view=page', () => {
  const id = '123e4567-e89b-42d3-a456-426614174030';
  const request = { actor: { id: 'synthetic' }, facilityId: 'synthetic-facility', correlationId: 'page-view-correlation',
    header: (name: string) => (name === 'x-purpose-of-use' ? 'direct-care' : undefined) };
  // The pipe main.ts installs on every route.
  const query = (value: object) => createValidationPipe().transform(value,
    { type: 'query', metatype: DocumentDownloadQueryDto }) as Promise<DocumentDownloadQueryDto>;

  it('hands view=page to the service, and nothing when it is absent; the request row keeps its action', async () => {
    const documents = { createDownload: jest.fn() };
    const instance = new DocumentController(documents as never, {} as never);
    instance.download(id, await query({ view: 'page' }), request as never);
    instance.download(id, await query({}), request as never);
    expect(documents.createDownload.mock.calls.map(([document, , view]) => [document, view]))
      .toEqual([[id, 'page'], [id, undefined]]);
    expect(Reflect.getMetadata(AUDIT_ACTION, DocumentController.prototype.download)).toBe('ehr.document.download.request');
    // The query is validated only while the handler declares its class.
    expect(Reflect.getMetadata('design:paramtypes', DocumentController.prototype, 'download')[1])
      .toBe(DocumentDownloadQueryDto);
  });

  it.each([['another word', 'file'], ['upper case', 'PAGE'], ['an empty value', ''], ['two values', ['page', 'page']]])(
    'answers 400 VALIDATION_FAILED naming view for %s', async (_name, view) => {
      const refusal = await query({ view }).catch((error: unknown) => error);
      expect(refusal).toMatchObject({ status: 400, code: 'VALIDATION_FAILED' });
      expect(JSON.stringify(refusal)).toContain('"field":"view"');
    });
});
