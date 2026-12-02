import { setTimeout as delay } from 'node:timers/promises';
import { agentConfiguration, startReporting, TokenAgent } from './agent.mjs';
// Health checks must not acquire credentials, rotate, remove, or write tokens.
if (process.argv.includes('--healthcheck')) {
  await import('./health.mjs');
} else {
const reporting = await startReporting(process.env);
// A start that fails is reported by a fixed code, then fails as before.
const failed = async (code, error) => {
  reporting.report(code);
  await reporting.flush(2_000);
  throw error;
};
let agent;
try {
  agent = new TokenAgent(agentConfiguration(process.env));
} catch (error) {
  await failed('WORKLOAD_TOKEN_AGENT_CONFIGURATION_INVALID', error);
}
let stopping = false;
process.on('SIGTERM', () => { stopping = true; });
process.on('SIGINT', () => { stopping = true; });
try {
  await agent.start();
} catch (error) {
  await failed('WORKLOAD_TOKEN_AGENT_START_FAILED', error);
}
let nextRenewal = 0;
while (!stopping) {
  if (Date.now() >= nextRenewal) {
    try {
      await agent.renew();
      nextRenewal = Date.now() + 90_000;
    } catch {
      // Never log token material, credentials, response bodies, or SDK errors.
      process.stderr.write('Workload token renewal unavailable\n');
      // A fixed code only; the reporter sends one a minute at most.
      reporting.report('WORKLOAD_TOKEN_RENEWAL_FAILED');
      nextRenewal = Date.now() + 10_000;
    }
  }
  await agent.purgeExpired();
  await delay(1000);
}
await agent.clear();
await reporting.flush(2_000);

}
