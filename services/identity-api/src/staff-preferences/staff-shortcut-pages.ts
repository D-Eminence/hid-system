/**
 * SX-7: the website's pages a Home shortcut may name, from the website's own
 * page registry (hid-system#258, comment 8174131533, 29 December 2026). The
 * sample pages (wards, icu, dental and others) are here on purpose: Home
 * offers them at the demo hospital.
 *
 * Only a list of addresses: Home itself hides a page the person cannot open.
 * A page the website adds must be added here, and this service released,
 * before the website release that offers it: until then a save that names it
 * is refused (SHORTCUT_UNKNOWN), and only that save.
 */
export const STAFF_SHORTCUT_PAGES: readonly string[] = Object.freeze([
  'ambulance', 'appointments', 'audit', 'billing', 'bloodbank', 'clinical', 'dental', 'emergency',
  'emergency-department', 'end-of-day', 'facility', 'help', 'hr', 'icu', 'in-person-check', 'inpatient',
  'institutions', 'insurance', 'journey', 'laboratory', 'maternity', 'nursing', 'nursing-tasks', 'ocr', 'onboarding',
  'ordered-by-me', 'outreach', 'patient-billing', 'patients', 'payment-setup', 'payments', 'pharmacy', 'platform',
  'policies', 'price-list', 'procurement', 'quality', 'radiology', 'reading-quality', 'referrals', 'registration',
  'reports', 'requests', 'services', 'setup', 'shifts', 'staff', 'start-outreach-group', 'supply', 'surgery',
  'take-payment', 'telemedicine', 'triage', 'vehicles', 'waiting-list', 'ward-config', 'wards',
  // The laboratory's pages.
  'laboratory/new', 'laboratory/new-walk-in', 'laboratory/results', 'laboratory/settings', 'laboratory/tests',
  'laboratory/till', 'laboratory/work',
  // The pharmacy's pages.
  'pharmacy/prescriptions', 'pharmacy/products', 'pharmacy/sales', 'pharmacy/sell', 'pharmacy/settings',
  'pharmacy/stock', 'pharmacy/till',
]);

/** Whether an address is one of the pages above. */
export function isStaffShortcutPage(value: string): boolean {
  return STAFF_SHORTCUT_PAGES.includes(value);
}

/**
 * The shape of a page address, as 0206's staff_shortcut_pages_valid: small
 * letters and single hyphens between them, at most one slash, 2 to 40
 * characters. So no UUID, Health ID, match reference, number or query string
 * passes, whether the page is known here or not.
 */
export const SHORTCUT_PAGE_SHAPE = /^[a-z]+(-[a-z]+)*(\/[a-z]+(-[a-z]+)*)?$/;
export const SHORTCUT_PAGE_MIN_LENGTH = 2;
export const SHORTCUT_PAGE_MAX_LENGTH = 40;

/** Whether a string has the shape of a page address. */
export function hasShortcutPageShape(value: string): boolean {
  return value.length >= SHORTCUT_PAGE_MIN_LENGTH && value.length <= SHORTCUT_PAGE_MAX_LENGTH && SHORTCUT_PAGE_SHAPE.test(value);
}
