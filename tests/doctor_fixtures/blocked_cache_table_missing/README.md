# blocked_cache_table_missing

- **FM**: `fm-caches_indexes-blocked-cache-table-missing` (P0)
- **Subsystem**: caches_indexes
- **Detect**: `schema.tables` check goes to `error` with
  `Missing tables: blocked_issues_cache`. This is the structural twin of the
  FTS-missing false-negative bug (br-#152) — the detector must surface the
  finding, not spuriously OK.
- **Repair contract**: For an otherwise admitted current-version layout,
  `--repair` uses `fm-schemas-current-runtime-maintenance` to recreate the
  derived cache and its index in place, inside the dedicated maintenance
  transaction, and mark the cache stale. The invocation reports remaining
  findings and ends without JSONL reconstruction or additional fixers.
- **Replay**: With `REPLAY_IDEMPOTENCE=1`, verify the maintenance audit and
  stale warning before authorizing a second repair. Only a blocked cache
  rebuild is expected. The third invocation must report a verified no-op
  and record no actions.
- **Round-trip scope**: In both modes undo targets the first maintenance
  run. The main database must survive best-effort undo. The fixture makes
  no claim of byte-for-byte family restoration.
- **Expected exit codes**:
    - detect: 1 (error present)
    - repair: 0 or 2 (maintenance complete; other findings may remain)
    - undo: best-effort; the fixture checks that the database remains present
