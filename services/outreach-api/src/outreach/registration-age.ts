import { DomainProblem } from '../common/problem';

/** 409: the saved age is not the one the page showed. details.ageYears is the saved one, for the page to show. */
export function ageChanged(savedAgeYears: number): DomainProblem {
  return new DomainProblem(409, 'OUTREACH_AGE_CHANGED',
    'Somebody else changed this age. Check the saved age before you change it.', undefined,
    { details: { ageYears: savedAgeYears } });
}

export function ageOfRemovedRegistration(): DomainProblem {
  return new DomainProblem(409, 'OUTREACH_REGISTRATION_REDACTED',
    'This registration has been removed, so its age cannot be changed.');
}

/**
 * 0180's refusals of a correction as problems, matched by its messages; undefined for any other error. The service
 * holds the registration's lock and has compared the age, so OUTREACH_AGE_CHANGED cannot come from the database here.
 */
export function ageCorrectionRefusal(error: unknown): DomainProblem | undefined {
  if (typeof error !== 'object' || error === null) return undefined;
  const { code, message, constraint } = error as { code?: unknown; message?: unknown; constraint?: unknown };
  if (message === 'OUTREACH_REGISTRATION_REDACTED') return ageOfRemovedRegistration();
  if (message === 'OUTREACH_AGE_HEALTH_ID_EXISTS') {
    return new DomainProblem(409, 'OUTREACH_AGE_HEALTH_ID_EXISTS',
      "This person has their own sign-in for their Health ID, so the age can't be changed to under 18 here. "
        + 'The age was not changed. Contact Health ID support.');
  }
  if (message === 'OUTREACH_GUARDIAN_REQUIRED') {
    return new DomainProblem(422, 'OUTREACH_GUARDIAN_REQUIRED',
      'This person is under 18. Enter the name of the parent or guardian who agreed.');
  }
  // MaxLength (validator.js) counts some characters differently from Postgres' length(): a 422, not a 500.
  if (code === '23514' && constraint === 'registration_age_corrections_guardian_name_check') {
    return new DomainProblem(422, 'OUTREACH_GUARDIAN_REQUIRED',
      'Enter the name of the parent or guardian in 2 to 120 characters.');
  }
  return undefined;
}
