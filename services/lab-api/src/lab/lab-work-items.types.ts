export interface AcceptEhrLabOrderCommand {
  sourceEhrOrderId: string;
  sourceEhrOrderVersion: number;
  sourceEncounterId: string;
  patientId: string;
  orderingFacilityId: string;
  testCodeSystem: string;
  testCode: string;
  testName: string;
  priority: 'routine' | 'urgent' | 'asap' | 'stat';
  clinicalIndication?: string;
  requestedBy: string;
  requestedAt: string;
}

export interface LabWorkItemResult {
  id: string;
  patientId: string;
  facilityId: string;
  /** Absent on a work item from another facility's order route (P4c, PRIV P4.3). */
  sourceEhrOrderId?: string;
  sourceEhrOrderVersion: number;
  status: 'accepted';
  priority: AcceptEhrLabOrderCommand['priority'];
  acceptedAt: string | Date;
  version: number;
  /** A route-backed work item's route (P4c, SPEC-FINAL §10.2). */
  orderRoute?: import('./order-route-cards').WorkItemOrderRoute;
  /**
   * Its patient: on a route-backed work item only while the route allows a
   * read (P10.5); on this facility's own work item only while
   * OWN_WORK_PATIENT_CARD_ENABLED is on and the member may read it (0124).
   */
  patient?: import('./order-route-cards').WorkItemRoutePatient;
  /**
   * The request's clinical information (null when the EHR sent none), on the
   * reads of a same-facility work item only: never on a route-backed one, and
   * not in the acceptance answer.
   */
  clinicalIndication?: string | null;
  /**
   * Its bill badge (BILL-1, commercial.work_item_bills), only when it has a
   * live bill line; absent means "Not billed", or that billing is not set up
   * here. It names no patient.
   */
  bill?: import('./lab-work-item-bills').LabWorkItemBill;
}
