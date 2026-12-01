// controller -> nginx -> API -> PostgreSQL: GET /exercises runs one query
// per request on main-db, so this adds the API -> database hop to healthz.js.
// The login (password hashing) happens once in setup(), outside the numbers.
import http from 'k6/http';
import { check, fail } from 'k6';
import { BASE, options as base, summary } from './lib.js';

export const options = base('exercises');

const user = {
  username: 'perfk6',
  email: 'perf-k6@example.com',
  password: __ENV.PERF_PASSWORD || 'perf-k6-lab-only-password',
};
const json = { headers: { 'Content-Type': 'application/json' } };

export function setup() {
  // 201 the first time, an error status once the user exists: either is fine.
  http.post(`${BASE}/auth/register`, JSON.stringify(user), json);
  const r = http.post(`${BASE}/auth/login`, JSON.stringify({ email: user.email, password: user.password }), json);
  if (r.status !== 200) fail(`login failed: ${r.status} ${r.body}`);
  return { token: r.json('access_token') };
}

export default function (data) {
  const r = http.get(`${BASE}/exercises`, { headers: { Authorization: `Bearer ${data.token}` } });
  check(r, { 'status 200': (x) => x.status === 200 });
}

export const handleSummary = summary;
