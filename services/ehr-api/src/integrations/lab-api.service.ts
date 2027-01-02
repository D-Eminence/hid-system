import { Injectable } from '@nestjs/common';
import { LabApiClient,LabApiProblem,type LabAcceptEhrOrderInput } from '@hid/api-client';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext,HidRequest } from '../common/request-context';
import { getEnvironment } from '../config/environment';
import { ServiceWorkloadIdentityService } from './service-workload-identity.service';

@Injectable()
export class LabApiService {
  private readonly client:LabApiClient;
  constructor(workloadIdentity:ServiceWorkloadIdentityService){const environment=getEnvironment();this.client=new LabApiClient({baseUrl:environment.LAB_API_URL,timeoutMs:10_000,internalServiceToken:environment.LAB_INTERNAL_SERVICE_TOKEN,
    ...(environment.LAB_SERVICE_IDENTITY_MODE==='jwt'?{serviceAuthorizationProvider:()=>workloadIdentity.authorization('lab')}:{})});}
  /**
   * A request by name only carries both codes null (0166). `signal` (ORD-6's group sends, the time left before their
   * deadline) cuts the call off, Lab's answer's body included (@hid/api-client holds it until the body is read): a
   * send cut off is 503 LAB_SERVICE_UNAVAILABLE, as an unreachable Lab is.
   */
  acceptEhrOrder(context:DataAccessContext,input:LabAcceptEhrOrderInput,key:string,signal?:AbortSignal) {
    return this.translate(this.client.acceptEhrOrder(input,this.context(context),key,signal));
  }
  patientReleasedResults(request:HidRequest,cursor?:string,signal?:AbortSignal) {
    return this.translate(this.client.patientReleasedResults({correlationId:request.correlationId,facilityId:'',purposeOfUse:'patient-self',
      authorization:request.header('authorization'),cookie:request.header('cookie'),origin:request.header('origin')},cursor,signal));
  }
  /**
   * `markCorrections`: the chart summary only, which shows the newest results and lists those being corrected apart. The
   * staff chat never asks for them: it reads every result, page by page, and labels each as verified and released.
   */
  staffReleasedResults(context:DataAccessContext,patientId:string,cursor?:string,signal?:AbortSignal,
    options:{markCorrections?:boolean}={}) {
    return this.translate(this.client.staffReleasedResults(patientId,this.context(context),cursor,signal,options));
  }
  private context(context:DataAccessContext) {
    if(!context.authorization&&!context.userCookie) throw new DomainProblem(503,'LAB_SERVICE_AUTH_UNAVAILABLE','Authenticated Lab service delegation is unavailable');
    return {authorization:context.authorization,cookie:context.userCookie,csrfToken:context.csrfToken,
      origin:context.origin,correlationId:context.correlationId,facilityId:context.facilityId,
      purposeOfUse:context.purposeOfUse};
  }
  private async translate<T>(operation:Promise<T>):Promise<T>{try{return await operation;}catch(error){if(error instanceof LabApiProblem){const payload=error.payload as {code?:unknown;detail?:unknown};throw new DomainProblem(error.status,typeof payload?.code==='string'?payload.code:'LAB_SERVICE_ERROR',typeof payload?.detail==='string'?payload.detail:'Lab service request failed');}throw new DomainProblem(503,'LAB_SERVICE_UNAVAILABLE','Lab service is unavailable');}}
}
