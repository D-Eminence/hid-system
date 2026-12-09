import type { ErrorEvent, Event, EventHint, Exception, StackFrame } from '@sentry/node';
import { TAG_RULES } from './tags';

/**
 * Privacy allowlist for backend error events.
 *
 * Events are REBUILT from a small allowlist instead of having known-sensitive
 * keys deleted: anything a future SDK version (or an integration) adds is
 * dropped by default. Patient data can appear in request URLs, bodies,
 * headers, exception messages (Postgres and validation errors echo values),
 * local variables and source context, so none of those are ever copied.
 */

/**
 * Tag names an event may carry. Each value must also match its rule in
 * tags.ts (a route template, a fixed code, a SQLSTATE), or the tag is
 * dropped. There is no correlation id (a join key to a patient's request)
 * and no status (only unexpected 500s and crashes are sent).
 */
export const ALLOWED_TAGS = ['service', 'release_id', 'route', 'code', 'sqlstate'] as const;

const LEVELS = new Set(['fatal', 'error', 'warning', 'log', 'info', 'debug']);
const MAX_TAG_LENGTH = 200;
const MAX_FRAMES = 100;
const MAX_EXCEPTIONS = 10;
const MAX_IDENTIFIER_LENGTH = 200;

function safeString(value: unknown, max = MAX_IDENTIFIER_LENGTH): string | undefined {
  return typeof value === 'string' && value.length > 0 ? value.slice(0, max) : undefined;
}

function safeNumber(value: unknown): number | undefined {
  return typeof value === 'number' && Number.isFinite(value) ? value : undefined;
}

/** Exception class names and mechanism types are code identifiers, never data. */
function safeIdentifier(value: unknown): string | undefined {
  const text = safeString(value);
  return text !== undefined && /^[A-Za-z_$][\w$.\-]*$/.test(text) ? text : undefined;
}

/**
 * Keeps file names relative so a developer's home directory or other host path
 * never leaves the process. Paths under the working directory become relative
 * to it; dependency paths keep only the node_modules suffix; anything else
 * keeps only its base name.
 */
export function relativeFilename(value: unknown, cwd: string = safeCwd()): string | undefined {
  let filename = safeString(value, 1024);
  if (filename === undefined) return undefined;
  filename = filename.replace(/^file:\/\//, '').replace(/\\/g, '/');
  if (filename.startsWith('node:')) return filename.slice(0, MAX_IDENTIFIER_LENGTH);
  const isAbsolute = filename.startsWith('/') || /^[A-Za-z]:\//.test(filename);
  if (!isAbsolute) return filename.slice(0, MAX_IDENTIFIER_LENGTH);
  const base = cwd.replace(/\\/g, '/').replace(/\/+$/, '');
  if (base.length > 1 && filename.startsWith(`${base}/`)) {
    return filename.slice(base.length + 1).slice(0, MAX_IDENTIFIER_LENGTH);
  }
  const dependency = filename.lastIndexOf('/node_modules/');
  if (dependency >= 0) return filename.slice(dependency + 1).slice(0, MAX_IDENTIFIER_LENGTH);
  return filename.slice(filename.lastIndexOf('/') + 1).slice(0, MAX_IDENTIFIER_LENGTH);
}

function safeCwd(): string {
  try {
    return process.cwd();
  } catch {
    return '';
  }
}

/*
 * Stack frames must never carry text from the error MESSAGE. `error.stack` is
 * "<name>: <message>\n    at ...", and Sentry's node stack-line parser is not
 * anchored: it turns "at <fn> (<file>:<line>:<col>)" or "at <x>:<n>:<n>"
 * found ANYWHERE in any line into a frame, so a multi-line message (Postgres
 * echoes bad input verbatim, newlines included) can forge frames whose
 * function, filename, module, lineno and colno are patient data. A guess
 * about which message lines "look like" frames cannot be complete, so:
 *
 * 1. Structural: with the SDK's hint (always present on the SDK's path),
 *    Sentry's own frames are discarded and the frames are parsed again, with
 *    Sentry's parser, from the text AFTER the message only
 *    (stackAfterMessage). The message is located exactly where V8 puts it:
 *    starting on the first line, after "<name>: " (or at the very start),
 *    and ending at a line break or the end of the stack. When it cannot be
 *    located (the stack was overwritten, or the message changed after the
 *    stack was formatted) no frames are sent at all. Exceptions other than
 *    the thrown one (none today: linkedErrors is off) keep no frames either.
 * 2. Field allowlist on every frame that is kept:
 *    - a frame is kept only with a numeric line number;
 *    - on the SDK's path, only frames of files under the working directory
 *      or this repository's root (the service, its node_modules and the
 *      shared packages), `node:` internals and `<anonymous>`, as absolute,
 *      normalized paths: a frame naming any other file is dropped whole;
 *    - a filename only if it is `node:...`, `<anonymous>` or a space-free
 *      [A-Za-z0-9_./@-] path ending in .js/.mjs/.cjs/.ts (after relativizing);
 *    - a function name only if it is identifier-shaped, else "?";
 *    - `module` is rebuilt from the cleaned filename, never copied.
 */
const SAFE_FILENAME = /^[A-Za-z0-9_./@-]+\.(?:js|mjs|cjs|ts)$/;
const SAFE_FUNCTION = /^(?:async |new )?[A-Za-z_$][\w$]*(?:\.[A-Za-z_$<>][\w$<>]*)*(?: \[as [A-Za-z_$][\w$]*\])?$/;

function safeFilename(value: unknown): string | undefined {
  const filename = relativeFilename(value);
  if (filename === undefined) return undefined;
  if (filename === '<anonymous>') return filename;
  if (/^node:[A-Za-z0-9_./-]+$/.test(filename)) return filename;
  return SAFE_FILENAME.test(filename) ? filename : undefined;
}

function moduleFromFilename(filename: string): string | undefined {
  if (!SAFE_FILENAME.test(filename)) return undefined;
  return filename.replace(/^node_modules\//, '').replace(/\.(?:js|mjs|cjs|ts)$/, '').replace(/\//g, '.');
}

function normalizedPath(value: string): string {
  return value.replace(/^file:\/\//, '').replace(/\\/g, '/').replace(/\/+$/, '');
}

/**
 * Directories whose files may appear in a frame: the working directory (the
 * service and its node_modules) and the repository root this package sits in
 * (packages/server-telemetry/{src,dist} -> ../../..), which holds the shared
 * packages (e.g. /app in the images, where services run from
 * /app/services/<name>).
 */
function trustedRoots(): string[] {
  const roots = [normalizedPath(safeCwd()), normalizedPath(pathResolve(__dirname, '..', '..', '..'))];
  return roots.filter((root) => root.length > 1);
}

function pathResolve(...parts: string[]): string {
  try {
    // eslint-disable-next-line @typescript-eslint/no-require-imports
    return (require('node:path') as typeof import('node:path')).resolve(...parts);
  } catch {
    return '';
  }
}

/** A real code location: node internals, <anonymous>, or a normalized absolute path under a trusted root. */
export function isTrustedFrameFile(value: unknown, roots: readonly string[] = trustedRoots()): boolean {
  if (typeof value !== 'string') return false;
  if (value === '<anonymous>' || /^node:[A-Za-z0-9_./-]+$/.test(value)) return true;
  const path = normalizedPath(value);
  if (/(?:^|\/)\.\.?(?:\/|$)/.test(path)) return false;
  return roots.some((root) => root.length > 1 && path.startsWith(`${root}/`));
}

function scrubFrame(frame: StackFrame): StackFrame | undefined {
  const lineno = safeNumber(frame.lineno);
  if (lineno === undefined) return undefined;
  const out: StackFrame = {};
  const filename = safeFilename(frame.filename);
  if (filename !== undefined) {
    out.filename = filename;
    const module = moduleFromFilename(filename);
    if (module !== undefined) out.module = module;
  }
  const fn = safeString(frame.function);
  out.function = fn !== undefined && SAFE_FUNCTION.test(fn) ? fn : '?';
  out.lineno = lineno;
  const colno = safeNumber(frame.colno);
  if (colno !== undefined) out.colno = colno;
  if (typeof frame.in_app === 'boolean') out.in_app = frame.in_app;
  return out;
}

function isErrorLike(value: unknown): value is Error {
  if (value instanceof Error) return true;
  try {
    return Object.prototype.toString.call(value) === '[object Error]';
  } catch {
    return false;
  }
}

/**
 * The part of `error.stack` after the error's message (its frame lines,
 * without the leading line break), or undefined when the message is not
 * exactly where V8 writes it: on the first line, after "<name>: " or at the
 * very start, and followed by a line break or the end of the stack. With an
 * empty message the header is the first line. When several placements fit,
 * the one that ends last is used, so the result never includes message text.
 * Never throws.
 */
export function stackAfterMessage(value: unknown): string | undefined {
  if (!isErrorLike(value)) return undefined;
  try {
    const { stack, message } = value;
    if (typeof stack !== 'string' || typeof message !== 'string') return undefined;
    const firstBreak = stack.indexOf('\n');
    if (message === '') {
      // V8's header is then the name alone, on one line; a name holding a line
      // break (or a header that is not on the first line) gives no frames.
      const name = (value as { name?: unknown }).name;
      const firstLine = firstBreak < 0 ? stack : stack.slice(0, firstBreak).replace(/\r$/, '');
      if (typeof name === 'string' && (/[\r\n]/.test(name) || (name !== '' && firstLine !== name && !firstLine.startsWith(`${name}: `)))) return undefined;
      return firstBreak < 0 ? '' : stack.slice(firstBreak + 1);
    }
    const firstLineEnd = firstBreak < 0 ? stack.length : firstBreak;
    let end: number | undefined;
    for (let at = stack.indexOf(message); at >= 0 && at <= firstLineEnd; at = stack.indexOf(message, at + 1)) {
      if (at > 0 && !stack.slice(0, at).endsWith(': ')) continue;
      const after = at + message.length;
      if (after === stack.length || stack.startsWith('\n', after) || stack.startsWith('\r\n', after)) end = after;
    }
    if (end === undefined) return undefined;
    return stack.slice(end).replace(/^\r?\n/, '');
  } catch {
    return undefined;
  }
}

/** Sentry's stack parser: stack text -> frames, oldest first. */
export type StackParser = (stack: string, skipFirstLines?: number, framesToPop?: number) => StackFrame[];

/** The parser the SDK itself uses (`defaultStackParser`); loaded only when an event is scrubbed. */
function sdkStackParser(): StackParser {
  // eslint-disable-next-line @typescript-eslint/no-require-imports
  return (require('@sentry/node') as typeof import('@sentry/node')).defaultStackParser;
}

/**
 * The frames that may be sent for the thrown exception: parsed only from the
 * text after its message, then limited to trusted files. Null (no stack
 * trace at all) when the original exception is not an error or its message
 * cannot be located.
 */
function framesAfterMessage(originalException: unknown, parser: StackParser): StackFrame[] | null {
  const text = stackAfterMessage(originalException);
  if (text === undefined) return null;
  if (text === '') return [];
  try {
    const roots = trustedRoots();
    return parser(v8FrameLines(text), 0).filter((frame) => isTrustedFrameFile(frame.filename, roots));
  } catch {
    return null;
  }
}

/** One V8 stack frame line: exactly four spaces, "at ", then the frame. */
const V8_FRAME_LINE = /^ {4}at \S/;

/**
 * The leading run of V8-shaped frame lines. V8 writes its frames as one
 * contiguous block, so anything else (a custom stack's extra text, an appended
 * "Caused by: ..." block, a multi-line name) ends the frames; nothing after it
 * is parsed, even when it is shaped like a frame.
 */
export function v8FrameLines(text: string): string {
  const lines = text.split(/\r?\n/);
  const frames: string[] = [];
  for (const line of lines) {
    if (!V8_FRAME_LINE.test(line)) break;
    frames.push(line);
  }
  return frames.join('\n');
}

/** Exception types must look like a class name; anything else becomes "Error". */
const SAFE_EXCEPTION_TYPE = /^[A-Z][A-Za-z0-9_$]*$/;
function safeExceptionType(value: unknown): string | undefined {
  const text = safeString(value, 100);
  return text !== undefined && SAFE_EXCEPTION_TYPE.test(text) ? text : undefined;
}

/**
 * `frames`: undefined keeps the event's own frames (field rules only; used
 * only when there is no SDK hint), null keeps none, an array replaces them.
 */
function scrubException(exception: Exception, frames?: StackFrame[] | null): Exception {
  const out: Exception = { type: safeExceptionType(exception.type) ?? 'Error' };
  const mechanism = exception.mechanism;
  if (mechanism && typeof mechanism === 'object') {
    out.mechanism = {
      type: safeIdentifier(mechanism.type) ?? 'generic',
      ...(typeof mechanism.handled === 'boolean' ? { handled: mechanism.handled } : {}),
    };
  }
  const source = frames === undefined ? exception.stacktrace?.frames : frames;
  if (Array.isArray(source)) {
    // Sentry orders frames oldest-first; keep the newest (closest to the throw).
    out.stacktrace = {
      frames: source.slice(-MAX_FRAMES).map(scrubFrame).filter((frame): frame is StackFrame => frame !== undefined),
    };
  }
  return out;
}

function constructorName(value: unknown): string | undefined {
  if (!(value instanceof Error)) return undefined;
  try {
    return safeExceptionType(value.constructor?.name);
  } catch {
    return undefined;
  }
}

/**
 * Sentry `beforeSend` hook. Returns a brand-new event containing only:
 * event_id, timestamp, platform, level, environment, the allowlisted tags and
 * exception types with stack frames. Events without an exception are dropped.
 */
export function scrubEvent(
  event: Event | ErrorEvent | null | undefined,
  hint?: EventHint,
  stackParser?: StackParser,
): ErrorEvent | null {
  if (!event || typeof event !== 'object') return null;
  const values = event.exception?.values;
  if (!Array.isArray(values) || values.length === 0) return null;

  // The SDK always passes a hint. Only the thrown (last) exception
  // corresponds to hint.originalException; its frames are rebuilt from the
  // stack text after its message, and any other exception keeps none.
  // Without a hint (direct calls only) the event's frames get the field
  // rules alone.
  const kept = values.slice(-MAX_EXCEPTIONS);
  let thrownFrames: StackFrame[] | null = null;
  if (hint !== undefined) {
    try {
      thrownFrames = framesAfterMessage(hint.originalException, stackParser ?? sdkStackParser());
    } catch {
      thrownFrames = null;
    }
  }
  const exceptions = kept.map((value, index) => {
    if (hint === undefined) return scrubException(value);
    return scrubException(value, index === kept.length - 1 ? thrownFrames : null);
  });
  // Errors that do not set `name` report as "Error"; use the class name instead.
  const thrown = exceptions[exceptions.length - 1];
  const className = constructorName(hint?.originalException);
  if (thrown && thrown.type === 'Error' && className) thrown.type = className;
  const out: Event = { exception: { values: exceptions } };

  const eventId = safeString(event.event_id, 64);
  if (eventId !== undefined && /^[0-9a-f]+$/i.test(eventId)) out.event_id = eventId;
  const timestamp = safeNumber(event.timestamp);
  if (timestamp !== undefined) out.timestamp = timestamp;
  const platform = safeIdentifier(event.platform);
  if (platform !== undefined) out.platform = platform;
  if (typeof event.level === 'string' && LEVELS.has(event.level)) out.level = event.level;
  const environment = safeString(event.environment, 64);
  if (environment !== undefined) out.environment = environment;

  const tags: Record<string, string> = {};
  const inputTags = event.tags ?? {};
  for (const key of ALLOWED_TAGS) {
    const value = (inputTags as Record<string, unknown>)[key];
    const text = safeString(value, MAX_TAG_LENGTH);
    if (text !== undefined && TAG_RULES[key](text)) tags[key] = text;
  }
  if (Object.keys(tags).length > 0) out.tags = tags;

  // Error events carry no `type` key; the cast only narrows the declared type.
  return out as ErrorEvent;
}
