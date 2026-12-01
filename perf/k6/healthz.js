// controller -> nginx -> API over loopback. /healthz touches no database, so
// host vs pasta differs only in the nginx -> API hop on local-app.
import http from 'k6/http';
import { check } from 'k6';
import { BASE, options as base, summary } from './lib.js';

export const options = base('healthz');

export default function () {
  const r = http.get(`${BASE}/healthz`);
  check(r, { 'status 200': (x) => x.status === 200 });
}

export const handleSummary = summary;
