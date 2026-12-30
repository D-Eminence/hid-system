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
});
