/**
 * Names that P4b lets into what Health ID shows or sends (SPEC 4.6, 6.1;
 * security critique S3). A person's name never goes into an email. The
 * invitee's name is shown to the invitee and stored; the inviter's display
 * name is shown on the invitation page only when it reads as a person's name;
 * the facility's name goes into the email only when nothing in it can become
 * a link.
 */

/**
 * A person's name: 2 to 6 words of letters and combining marks, joined by a
 * single space, apostrophe or hyphen. No digits, dots, '@', ':' or '/', so it
 * cannot carry an address, a domain or a link.
 */
export const STAFF_PERSON_NAME = /^[\p{L}\p{M}]+(?:[ '\-][\p{L}\p{M}]+){1,5}$/u;

/** Words that could make a name read as Health ID itself or its staff (whole words, any case). */
const RESERVED_WORDS = new Set(['healthid', 'hid', 'support', 'admin', 'administrator', 'ministry']);

/** True when the name names Health ID, support, an administrator or a ministry as a whole word. */
export function hasReservedWord(name: string): boolean {
  const words = name.toLowerCase().split(/[ '\-]+/u).filter(Boolean);
  return words.some((word, index) => RESERVED_WORDS.has(word) || (word === 'health' && words[index + 1] === 'id'));
}

/**
 * A stored person's name that may be shown (an inviter's, a clinician's): the
 * pattern, 2-80 characters and no reserved word. A name someone chooses now
 * is held to acceptableChosenStaffName, below.
 */
export function acceptableStaffPersonName(name: string): boolean {
  return name.length >= 2 && name.length <= 80 && STAFF_PERSON_NAME.test(name) && !hasReservedWord(name);
}

/**
 * A person's name as it is chosen now (Ola's S3 on #349, 7 December 2026):
 * 2 to 6 words, each a letter followed by letters and combining marks, so no
 * word is made of marks alone.
 */
export const CHOSEN_STAFF_PERSON_NAME = /^\p{L}[\p{L}\p{M}]*(?:[ '\-]\p{L}[\p{L}\p{M}]*){1,5}$/u;

/** Invisible code points: joiners, variation selectors, tags, the combining grapheme joiner and the like. */
export const DEFAULT_IGNORABLE = /\p{Default_Ignorable_Code_Point}/u;

/**
 * The name's shape, as 0171's auth.staff_person_name_acceptable checks it in
 * the database: in NFC, no invisible code point, the chosen-name pattern,
 * 2-80 characters (UTF-16 code units, as JavaScript counts them) and no
 * reserved word. The one-script rule is identity-api's alone.
 */
export function staffNameShapeAcceptable(name: string): boolean {
  return name.length >= 2 && name.length <= 80 && name.normalize('NFC') === name && !DEFAULT_IGNORABLE.test(name)
    && CHOSEN_STAFF_PERSON_NAME.test(name) && !hasReservedWord(name);
}

/**
 * Unicode scripts by their ISO 15924 codes, as Node 22 knows them (Unicode
 * 17.0), less Common and Inherited. A code the running engine does not know
 * is left out; its letters are then no letters there either.
 */
const SCRIPT_CODES = ('Adlm Aghb Ahom Arab Armi Armn Avst Bali Bamu Bass Batk Beng Berf Bhks Bopo Brah Brai Bugi '
  + 'Buhd Cakm Cans Cari Cham Cher Chrs Copt Cpmn Cprt Cyrl Deva Diak Dogr Dsrt Dupl Egyp Elba Elym Ethi Gara Geor '
  + 'Glag Gong Gonm Goth Gran Grek Gujr Gukh Guru Hang Hani Hano Hatr Hebr Hira Hluw Hmng Hmnp Hung Ital Java Kali '
  + 'Kana Kawi Khar Khmr Khoj Kits Knda Krai Kthi Lana Laoo Latn Lepc Limb Lina Linb Lisu Lyci Lydi Mahj Maka Mand '
  + 'Mani Marc Medf Mend Merc Mero Miao Mlym Modi Mong Mroo Mtei Mult Mymr Nagm Nand Narb Nbat Newa Nkoo Nshu Ogam '
  + 'Olck Onao Orkh Orya Osge Osma Ougr Palm Pauc Perm Phag Phli Phlp Phnx Plrd Prti Rjng Rohg Runr Samr Sarb Saur '
  + 'Sgnw Shaw Shrd Sidd Sidt Sind Sinh Sogd Sogo Sora Soyo Sund Sunu Sylo Syrc Tagb Takr Tale Talu Taml Tang Tavt '
  + 'Tayo Telu Tfng Tglg Thaa Thai Tibt Tirh Tnsa Todr Tols Toto Tutg Ugar Vaii Vith Wara Wcho Xpeo Xsux Yezi Yiii '
  + 'Zanb').split(' ');

const SCRIPTS: ReadonlyArray<readonly [string, RegExp]> = SCRIPT_CODES.flatMap((code) => {
  try {
    return [[code, new RegExp(`^\\p{Script_Extensions=${code}}$`, 'u')] as const];
  } catch {
    return [];
  }
});

/** Common and Inherited: spaces, apostrophes, hyphens and most combining marks go with any script. */
const ANY_SCRIPT = /^[\p{Script_Extensions=Common}\p{Script_Extensions=Inherited}]$/u;

/**
 * Writing systems that mix scripts by nature count as one (Unicode's
 * confusable detection, UTS #39, section 5.1): Japanese (Han, Hiragana,
 * Katakana), Korean (Han, Hangul) and Chinese with Bopomofo.
 */
const AUGMENTED: Readonly<Record<string, readonly string[]>> = {
  Hani: ['Hanb', 'Jpan', 'Kore'], Hira: ['Jpan'], Kana: ['Jpan'], Hang: ['Kore'], Bopo: ['Hanb'],
};

/** The scripts one character may belong to, or null for any script. */
function scriptsOf(character: string): Set<string> | null {
  if (ANY_SCRIPT.test(character)) return null;
  const scripts = new Set<string>();
  for (const [code, pattern] of SCRIPTS) {
    if (!pattern.test(character)) continue;
    scripts.add(code);
    for (const extra of AUGMENTED[code] ?? []) scripts.add(extra);
  }
  return scripts;
}

/**
 * True when every letter and mark of the name can belong to one script (the
 * owner's "one alphabet", 7 December 2026): a Cyrillic "А" in an otherwise
 * Latin name is refused, so a name cannot look like a colleague's. Each
 * character's Script_Extensions count, so a mark shared by several scripts
 * goes with any of them.
 */
export function singleScript(name: string): boolean {
  let common: Set<string> | undefined;
  for (const character of name) {
    const scripts = scriptsOf(character);
    if (scripts === null) continue;
    const before: Set<string> | undefined = common;
    common = before === undefined ? scripts : new Set([...before].filter((code) => scripts.has(code)));
    if (common.size === 0) return false;
  }
  return true;
}

/** A name as it is chosen: trimmed and in NFC, before acceptableChosenStaffName checks it. */
export function normalizeChosenStaffName(name: string): string {
  return name.trim().normalize('NFC');
}

/**
 * A person's name someone chooses now (their own name, SX-6, or an invitee's,
 * typed by an administrator): the shape 0171 checks again in the database,
 * and one script.
 */
export function acceptableChosenStaffName(name: string): boolean {
  return staffNameShapeAcceptable(name) && singleScript(name);
}

/** Text a mail client could turn into a link: a letter or digit, a dot and two letters ("hid-payroll.com"). */
export const DOMAIN_LIKE = /[\p{L}\p{N}]\.[\p{L}]{2}/u;

/**
 * notification-api's DeliverStaffInvitationDto facilityName pattern (SPEC 7),
 * kept identical so Identity never sends a name that route refuses (R5a).
 */
export const EMAIL_FACILITY_NAME = /^(?!.*:\/\/)(?!.*[\p{L}\p{N}]\.[\p{L}]{2})[^\p{Cc}\p{Cf}<>]{1,200}$/u;

/** The facility name the invitation email may show, or undefined ("a facility"). */
export function emailFacilityName(name: string | null | undefined): string | undefined {
  if (typeof name !== 'string') return undefined;
  return EMAIL_FACILITY_NAME.test(name) && !DOMAIN_LIKE.test(name) ? name : undefined;
}

/** The inviter's display name as the invitation page may show it, or null ("The facility administrator"). */
export function shownInviterName(name: string | null | undefined): string | null {
  if (typeof name !== 'string') return null;
  const trimmed = name.trim();
  return acceptableStaffPersonName(trimmed) ? trimmed : null;
}

/** 0171's identity.staff_record_name when the display name differs from the registered one. */
const REGISTERED_AS = /^(.+) \(registered as (.+)\)$/u;

/**
 * The inviter of a staff invitation as its pages may show it (the page the
 * invitee opens and a signed-in preview), or null ("The facility
 * administrator"). Since 0171 the database names the inviter as records do
 * (rename B, the owner's decision of 7 December 2026): the registered name,
 * or "<display name> (registered as <registered name>)" when the two differ.
 * Either is shown when each name in it reads as a person's name, by
 * shownInviterName's rule.
 */
export function shownStaffInviterName(name: string | null | undefined): string | null {
  const shown = shownInviterName(name);
  if (shown !== null || typeof name !== 'string') return shown;
  const trimmed = name.trim();
  const both = REGISTERED_AS.exec(trimmed);
  return both && shownInviterName(both[1]) === both[1] && shownInviterName(both[2]) === both[2] ? trimmed : null;
}
