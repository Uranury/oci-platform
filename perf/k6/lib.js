// Shared k6 options and summary output for the network-mode comparison.
// Env: BASE_URL (default http://10.0.2.15), RATE (requests/s, default 50),
// DURATION (default 60s), OUT (JSON summary path; perf/run.sh sets it).
export const BASE = __ENV.BASE_URL || 'http://10.0.2.15';

// A fixed, low arrival rate: the point is per-request latency, not the
// saturation point, so neither VM should be anywhere near busy.
export function options(name) {
  return {
    scenarios: {
      [name]: {
        executor: 'constant-arrival-rate',
        rate: Number(__ENV.RATE || 50),
        timeUnit: '1s',
        duration: __ENV.DURATION || '60s',
        preAllocatedVUs: 10,
        maxVUs: 50,
      },
    },
    summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
    // Scoped to the measured scenario, so setup()'s requests (register, a
    // slow password-hashing login) count neither as errors nor as latency.
    // The always-true thresholds only make k6 keep these sub-metrics.
    thresholds: {
      // Errors would make the latencies meaningless: fail the run instead.
      [`http_req_failed{scenario:${name}}`]: ['rate<0.001'],
      [`checks{scenario:${name}}`]: ['rate>0.999'],
      [`http_req_duration{scenario:${name}}`]: ['max>=0'],
      [`http_reqs{scenario:${name}}`]: ['count>=0'],
    },
  };
}

// The measured scenario's own metrics (see the thresholds above).
function scenarioMetric(data, metric) {
  const key = Object.keys(data.metrics).find((k) => k.startsWith(`${metric}{scenario:`));
  return data.metrics[key || metric].values;
}

// One line on stdout, the full metrics as JSON in OUT for compare.py.
export function summary(data) {
  const d = scenarioMetric(data, 'http_req_duration');
  const n = scenarioMetric(data, 'http_reqs').count;
  const fmt = (v) => v.toFixed(2);
  const line = `${n} requests, http_req_duration ms: med ${fmt(d.med)} p95 ${fmt(d['p(95)'])} p99 ${fmt(d['p(99)'])} max ${fmt(d.max)}\n`;
  const out = { stdout: line };
  // compare.py reads "measured": the scenario's own duration and count.
  const measured = { http_req_duration: d, http_reqs: n };
  if (__ENV.OUT) out[__ENV.OUT] = JSON.stringify({ measured, ...data }, null, 2);
  return out;
}
