import { readFileSync } from 'node:fs';
import { reconcile } from './reconcile.mjs';

const fixture = JSON.parse(readFileSync(new URL('./synthetic-demo.json', import.meta.url), 'utf8'));
console.log(JSON.stringify({dataset: fixture.dataset, dataScope: fixture.scope,
  ...reconcile(fixture.invoices, fixture.payments)}, null, 2));
