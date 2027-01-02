import { PasswordCheckQueue } from './password-check-queue';

describe('PasswordCheckQueue', () => {
  const turn = () => new Promise((resolve) => setImmediate(resolve));

  it('runs a few at a time, the rest in the order they came, and says who waited', async () => {
    const queue = new PasswordCheckQueue(2);
    const started: number[] = [];
    let running = 0;
    let most = 0;
    const answers = await Promise.all([0, 1, 2, 3, 4, 5].map((index) => queue.run(async (waited) => {
      started.push(index);
      running += 1;
      most = Math.max(most, running);
      await turn();
      running -= 1;
      return waited;
    })));
    expect(started).toEqual([0, 1, 2, 3, 4, 5]);
    expect(most).toBe(2);
    expect(answers).toEqual([false, false, true, true, true, true]);
    await expect(queue.run(async (waited) => waited)).resolves.toBe(false);
  });

  it('a check that fails gives its place to the next', async () => {
    const queue = new PasswordCheckQueue(1);
    const failing = queue.run(async () => { await turn(); throw new Error('refused'); });
    const next = queue.run(async () => 'checked');
    await expect(failing).rejects.toThrow('refused');
    await expect(next).resolves.toBe('checked');
  });

  it('one whose turn does not come in time leaves with 503 SIGN_IN_BUSY, unchecked, and the others keep their order', async () => {
    jest.useFakeTimers();
    try {
      const queue = new PasswordCheckQueue(1, 20_000);
      const checked: string[] = [];
      let leave = () => {};
      const first = queue.run(() => new Promise<void>((resolve) => { leave = resolve; }));
      const early = ['a', 'b'].map((name) => queue.run(async () => { checked.push(name); }).catch((error: unknown) => error));
      await jest.advanceTimersByTimeAsync(19_999);
      const late = ['c', 'd'].map((name) => queue.run(async () => { checked.push(name); }));
      await jest.advanceTimersByTimeAsync(1);
      expect(await Promise.all(early)).toEqual([0, 1].map(() => expect.objectContaining({ status: 503, code: 'SIGN_IN_BUSY' })));
      leave();
      await Promise.all([first, ...late]);
      expect(checked).toEqual(['c', 'd']);
      // Their places are free again, and no time limit is left running.
      expect(jest.getTimerCount()).toBe(0);
      await expect(queue.run(async (waited) => waited)).resolves.toBe(false);
    } finally {
      jest.useRealTimers();
    }
  });
});
