export type CampaignStatus = 'planned' | 'active' | 'closed';
export type CampaignRole = 'enumerator' | 'health_worker' | 'admin';
export interface OutreachCampaign {
  id: string; facilityId: string; name: string; services: string[]; status: CampaignStatus;
  startsAt: string; endsAt: string | null; rowVersion: number; createdAt: string; updatedAt: string;
}
/**
 * A campaign's members by name, and to its admins who could be added (campaignRole null), with the caller's role. To the
 * hospital's own administrator, a member or not, the same with the clinicians and nurses there as those who could be (0224).
 */
export interface CampaignStaff {
  yourRole: CampaignRole | null;
  /** Whom the caller may add: any staff as a campaign admin, clinicians and nurses as the hospital's administrator. */
  mayAdd: 'staff' | 'clinicians' | null;
  /** `seesFollowUps` to the hospital's administrator only, of members, clinicians and nurses: whether they may read sensitive results there today. */
  people: { membershipId: string; name: string; campaignRole: CampaignRole | null; seesFollowUps?: boolean }[];
}
export interface CampaignMember {
  id: string; campaignId: string; membershipId: string; role: CampaignRole; createdAt: string;
}
