import { DomainProblem } from '../common/problem';

/** How many sign-ins one service copy checks at the same time: as many as argon2 has threads (libuv's default). */
export const PASSWORD_CHECKS_AT_ONCE = 4;

/**
 * The longest a sign-in waits for its turn. The gateway gives a request up
 * after 30 seconds (gateway/nginx.conf.template), and nobody reads the answer
 * then. This leaves time for the check itself and what comes before it.
 */
export const LONGEST_WAIT_MS = 20_000;

/**
 * Lets a few sign-ins at a time through the slow password check, the rest in
 * the order they came. Checks started all at once finish no sooner and keep
 * the process from answering anything else, its database connections included.
 * One whose turn does not come in time leaves with 503 SIGN_IN_BUSY, whoever it
 * is for, before any account is looked up and without counting as a wrong
 * password, so that the places go to people who still wait for an answer.
 */
export class PasswordCheckQueue {
  private running = 0;
  private readonly waiting: (() => void)[] = [];

  constructor(private readonly atOnce = PASSWORD_CHECKS_AT_ONCE, private readonly longestWaitMs = LONGEST_WAIT_MS) {}

  /** Runs `check` when its turn comes; `waited` says whether others went first. */
  async run<Result>(check: (waited: boolean) => Promise<Result>): Promise<Result> {
    const waited = this.running >= this.atOnce;
    // The one that leaves hands its place over, so nobody steps in between.
    if (waited) await this.turn();
    else this.running += 1;
    try {
      return await check(waited);
    } finally {
      const next = this.waiting.shift();
      if (next) next();
      else this.running -= 1;
    }
  }

  private turn(): Promise<void> {
    return new Promise((resolve, reject) => {
      const go = () => {
        clearTimeout(tooLong);
        resolve();
      };
      const tooLong = setTimeout(() => {
        this.waiting.splice(this.waiting.indexOf(go), 1);
        reject(new DomainProblem(503, 'SIGN_IN_BUSY', 'Too many people are signing in at the moment'));
      }, this.longestWaitMs);
      this.waiting.push(go);
    });
  }
}
