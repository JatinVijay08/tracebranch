# TraceBranch — Database Foundation

## 1. Objective

Build the PostgreSQL foundation for TraceBranch's event-sourced execution runtime.

The database must support:

- Execution runs and their lifecycle.
- Multiple branches within a run.
- Shared historical prefixes between branches.
- Append-oriented execution events.
- Event ancestry reconstruction.
- Transactional event appends.
- Referential integrity across runs, branches and events.

**Database:** PostgreSQL

---

## 2. Database Schema

The initial database consists of three tables.

### 2.1 V001 — runs

The `runs` table represents an execution instance.

Important columns:

| Column             | Responsibility                     |
| ------------------ | ---------------------------------- |
| `run_id`           | UUID primary key                   |
| `task_description` | Description of the execution task  |
| `status`           | Current execution lifecycle status |
| `created_at`       | Creation timestamp                 |
| `updated_at`       | Last update timestamp              |

The status CHECK constraint restricts values to:

- CREATED
- RUNNING
- WAITING_APPROVAL
- COMPLETED
- FAILED
- CANCELLED

UUIDs are generated using `gen_random_uuid()` by default.

### 2.2 V002 — branches

The `branches` table represents alternative execution paths within a run.

Important columns:

| Column             | Responsibility                                |
| ------------------ | --------------------------------------------- |
| `branch_id`        | UUID primary key                              |
| `run_id`           | Owning execution run                          |
| `parent_branch_id` | Parent branch, NULL for root                  |
| `fork_event_id`    | Event at which the child branch forks         |
| `head_event_id`    | Latest event in the branch's complete history |
| `created_at`       | Branch creation timestamp                     |

Important constraints:

- `UNIQUE(run_id, branch_id)`
- Foreign key from `run_id` to `runs`.
- Composite self-referencing foreign key on `(run_id, parent_branch_id)`.
- CHECK constraint enforcing root/child consistency.

Root branch:

```text
parent_branch_id = NULL
fork_event_id    = NULL
```

Child branch:

```text
parent_branch_id = NOT NULL
fork_event_id    = NOT NULL
```

The `head_event_id` is initially NULL for a root branch. A child branch initially uses its fork event as its head.

### 2.3 V003 — execution_events

The `execution_events` table stores the event history.

Important columns:

| Column            | Responsibility                          |
| ----------------- | --------------------------------------- |
| `event_id`        | UUID primary key                        |
| `run_id`          | Owning run                              |
| `branch_id`       | Branch that authored the event          |
| `parent_event_id` | Immediate predecessor in event ancestry |
| `branch_sequence` | Sequence local to the branch            |
| `step_number`     | Logical agent step                      |
| `event_type`      | Event classification                    |
| `event_payload`   | JSONB event data                        |
| `schema_version`  | Event payload schema version            |
| `created_at`      | Event creation timestamp                |

Important constraints:

- Primary key on `event_id`.
- Composite uniqueness on `(run_id, event_id)`.
- Unique `(branch_id, branch_sequence)`.
- Foreign key on `(run_id, branch_id)` referencing branches.
- Self-referencing foreign key on `(run_id, parent_event_id)`.
- Positive branch sequence.
- Positive step number when supplied.
- Direct self-parent prevention.

The branches table also has two foreign keys referencing execution events:

- `(run_id, fork_event_id)` references `(run_id, event_id)`.
- `(run_id, head_event_id)` references `(run_id, event_id)`.

These constraints ensure that fork and head events belong to the same run as their branch.

---

## 3. Event Ancestry and Structural Sharing

TraceBranch uses structural sharing instead of copying historical events.

Example:

```text
Original Branch A:

A1 → A2 → A3 → A4 → A5
                  |
                  | Fork
                  v
Child Branch B:

                  A5 → B1 → B2 → B3
```

The complete history of Branch B is:

```text
A1 → A2 → A3 → A4 → A5 → B1 → B2 → B3
```

The events A1 through A5 remain associated with their original branch.

Branch B references A5 as its fork event. Its own future begins with B1.

### Important distinctions

**parent_event_id**

Identifies the immediate predecessor in event ancestry.

**branch_sequence**

Identifies the local position of an event within its authoring branch.

A child branch starts its own sequence at 1.

**head_event_id**

Identifies the latest event in the complete reconstructed history, including inherited events.

These concepts must not be treated as interchangeable.

---

## 4. Recursive CTE — Reconstructing Branch History

### Problem

A query restricted to:

```sql
WHERE branch_id = ...
```

returns only events authored by that branch.

It does not automatically include inherited events from its parent branch.

### Solution

Use a PostgreSQL recursive CTE to walk backwards from the branch head.

The recursive query consists of:

1. Anchor query: retrieve the branch's current head event.
2. Recursive query: find the parent event using `parent_event_id`.
3. Repeat until the parent event is NULL.
4. Order the result by descending depth to display chronological history.

### Example query

```sql
WITH RECURSIVE ancestry AS (

    -- Anchor: start from the branch head
    SELECT
        e.event_id,
        e.run_id,
        e.branch_id,
        e.parent_event_id,
        e.branch_sequence,
        e.event_type,
        0 AS depth

    FROM execution_events e
    JOIN branches b
        ON b.head_event_id = e.event_id
       AND b.run_id = e.run_id

    WHERE b.branch_id = :branch_id

    UNION ALL

    -- Recursive: retrieve the parent event
    SELECT
        p.event_id,
        p.run_id,
        p.branch_id,
        p.parent_event_id,
        p.branch_sequence,
        p.event_type,
        a.depth + 1

    FROM execution_events p
    JOIN ancestry a
        ON p.event_id = a.parent_event_id
       AND p.run_id = a.run_id
)

SELECT *
FROM ancestry
ORDER BY depth DESC;
```

`:branch_id` is a parameter placeholder. In pgAdmin, replace it with an actual UUID value and cast it using `::uuid`.

### Verification

A test dataset was created:

```text
Branch A:

A1 → A2 → A3

Branch B:

A3 → B1 → B2
```

Branch B was configured with:

- `parent_branch_id` referencing Branch A.
- `fork_event_id` referencing A3.
- `head_event_id` referencing B2.

The recursive CTE was executed starting from Branch B's head.

Expected and observed result:

```text
A1 → A2 → A3 → B1 → B2
```

This verified that inherited event history could be reconstructed without copying events.

---

## 5. Atomic Event Append

### Problem

Multiple workers may attempt to append events to the same branch simultaneously.

Suppose the current head is B2.

```text
Worker 1 reads B2
Worker 2 reads B2

Worker 1 wants to append B3
Worker 2 wants to append B3'
```

Both workers may attempt to create events with B2 as their parent.

This is a race condition.

### Chosen approach: Pessimistic row locking

Use a PostgreSQL transaction and `SELECT ... FOR UPDATE`.

The append operation follows:

```text
BEGIN
   |
   v
LOCK branch row
   |
   v
READ current head
   |
   v
INSERT new event
   |
   v
UPDATE branch head
   |
   v
COMMIT
```

The branch row lock serializes append operations that follow this protocol for the same branch.

If any operation fails before commit, the transaction is rolled back.

### Verification performed

- Successfully appended a new event.
- Updated the branch head to the new event.
- Triggered a duplicate primary-key error deliberately.
- Executed rollback.
- Verified that the previously committed branch head remained unchanged.

### Remaining verification

Concurrent append contention using two separate database sessions has not yet been tested.

The production append operation will be implemented in the Java control plane.

---

## 6. Database Verification Summary

| Capability                        | Verification          |
| --------------------------------- | --------------------- |
| Runs table                        | Created               |
| Branches table                    | Created               |
| Execution events table            | Created               |
| Root branch insertion             | Tested                |
| Child branch insertion            | Tested                |
| Same-run parent branch constraint | Tested                |
| Event-to-branch foreign key       | Created and inspected |
| Parent-event foreign key          | Created and inspected |
| Fork/head event foreign keys      | Created and inspected |
| Recursive ancestry reconstruction | Successfully tested   |
| Transactional event append        | Successfully tested   |
| Rollback behaviour                | Successfully tested   |

---

## 7. Known Limitations

The database foundation establishes the initial relational structure, but it does not yet provide every runtime guarantee.

Remaining work:

### Event immutability

The append-only model is an architectural decision. Database-level protection against UPDATE and DELETE still needs to be implemented through appropriate permissions or triggers.

### Ancestry validation

The foreign keys ensure that parent events belong to the same run. They do not independently guarantee that a branch's fork event belongs to its declared parent's ancestry.

Application-level validation is required.

### Cycle prevention

The direct self-parent CHECK constraint prevents an event from referencing itself.

Longer ancestry cycles still need protection.

### Concurrent append testing

The locking strategy has been selected and manually exercised in a single-session transaction. Two-session contention tests remain pending.

### Event schema evolution

The `schema_version` column exists, but the complete event catalogue and version migration policy are still to be defined.

### Query performance

Indexes, EXPLAIN ANALYZE, snapshots and ancestry query optimization will be addressed as the event volume grows.

---

## 8. Next Development Phase

Before beginning Spring Boot implementation, the SQL foundation will be strengthened through practical query exercises.

Planned learning sequence:

1. SELECT, WHERE, ORDER BY, LIMIT and NULL handling.
2. Joins and self-joins.
3. Aggregation and GROUP BY.
4. Subqueries and EXISTS.
5. CTEs and recursive CTEs.
6. Transactions and locking.
7. Indexes and EXPLAIN ANALYZE.

The goal is to independently write, understand, debug and optimize the queries required by TraceBranch's control plane.

---

## 9. Final Outcome

The initial PostgreSQL foundation is implemented and tested.

It provides:

- Durable relational structures for runs, branches and execution events.
- Shared-prefix branch representation.
- Event ancestry reconstruction.
- Database-level referential integrity.
- A selected transactional append strategy.

This foundation will serve as the persistence layer for the Java Spring Boot control plane and Python agent worker.
