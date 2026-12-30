/** How many sign-ins one service copy checks at the same time: as many as argon2 has threads (libuv's default). */
export const PASSWORD_CHECKS_AT_ONCE = 4;

/**
 * Lets a few sign-ins at a time through the slow password check, the rest in
 * the order they came. Checks started all at once finish no sooner and keep
 * the process from answering anything else, its database connections included.
 */
export class PasswordCheckQueue {
  private running = 0;
  private readonly waiting: (() => void)[] = [];

  constructor(private readonly atOnce = PASSWORD_CHECKS_AT_ONCE) {}

  /** Runs `check` when its turn comes; `waited` says whether others went first. */
  async run<Result>(check: (waited: boolean) => Promise<Result>): Promise<Result> {
    const waited = this.running >= this.atOnce;
    // The one that leaves hands its place over, so nobody steps in between.
    if (waited) await new Promise<void>((resolve) => { this.waiting.push(resolve); });
    else this.running += 1;
    try {
      return await check(waited);
    } finally {
      const next = this.waiting.shift();
      if (next) next();
      else this.running -= 1;
    }
  }
}
