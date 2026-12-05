# PostgreSQL 16.16 to 18.7 upgrade: results

Method: CloudNativePG logical replication, then a PgBouncer PAUSE, repoint and RESUME.
No pg_dump was used.

| Check | Result |
|---|---|
| Requests sent during the test | 3636 |
| Failed requests | 11, all while app pods were first moved to PgBouncer |
| Failed requests during the database switch | 0 |
| Slowest request in the whole run | 1438 ms |
| Posts acknowledged to the load test | 1813 |
| Load test posts found on 18 | 1813 |
| Rows on 16 missing or different on 18 (users, posts) | 0, 0 |

## The 11 failures
They happened while the old app pods, which had no preStop delay, were replaced.
After adding the delay, a restart under load added no failures.

## Database switch (PgBouncer log, 5 Dec 2026, UTC)
| Time | Event |
|---|---|
| 18:10:48.045 | PAUSE |
| 18:10:49.205 | RELOAD with PostgreSQL 18 settings |
| 18:10:49.547 | RESUME |

Traffic was held for about 1.5 s.
