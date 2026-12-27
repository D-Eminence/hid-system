/** A read's turn: waited for before it takes a connection, and given back once its query has really ended. */
export interface ReadTurn {
  /** True once the read has its turn; false when none came within waitMs, and then it must not run. */
  take(waitMs: number): Promise<boolean>;
  give(): void;
}

/**
 * The turns of one task's reads of one kind. The task's pool has 5 connections (workloads.ts): many such reads at once
 * would hold every one, and a save beside them would fail waiting for one. The rest wait here, in order and without a
 * connection; one that waits too long gets no turn and never runs.
 */
export class ReadTurns implements ReadTurn {
  private readonly waiting: Array<() => void> = [];

  constructor(private free: number) {}

  async take(waitMs: number): Promise<boolean> {
    if (this.free > 0) { this.free -= 1; return true; }
    return new Promise<boolean>((resolve) => {
      const timer = setTimeout(() => {
        this.waiting.splice(this.waiting.indexOf(turn), 1);
        resolve(false);
      }, waitMs);
      const turn = () => { clearTimeout(timer); resolve(true); };
      this.waiting.push(turn);
    });
  }

  /** A turn back: straight to the first read still waiting, else free. */
  give(): void {
    const next = this.waiting.shift();
    if (next) next();
    else this.free += 1;
  }
}
