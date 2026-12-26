# TraceBranch — Architecture Decisions

This document records the architectural decisions governing TraceBranch's execution runtime, database model and reliability guarantees.

Accepted decisions represent the chosen architectural direction. Implementation status is tracked separately.

---

## ADR-001: Event-Sourced Execution History

**Status:** Accepted

### Context

TraceBranch needs to preserve complete agent execution history, support branching, and allow previous execution states to be reconstructed.

Storing only the latest execution state would lose the sequence of actions and observations that led to it.

### Decision

Use an **append-only event log as the source of truth**.

- Every meaningful execution occurrence is recorded as an event.
- Current execution state is reconstructed by applying events in order.
- Read-optimized projections are maintained separately for efficient querying and dashboard access.
- Snapshots may be introduced later to reduce the cost of reconstructing long histories.

### Consequences

- Complete execution history is preserved.
- Historical states can be reconstructed.
- Projections improve read performance but are derived data, not the source of truth.
- Event ordering, schema evolution, and durable persistence must be handled carefully.
- Event immutability must be enforced to preserve historical correctness.

---

## ADR-002: Shared-Prefix Branching Through Structural Sharing

**Status:** Accepted

### Context

TraceBranch must support creating alternative execution paths from an earlier point without duplicating the entire execution history.

Copying all previous events into every new branch would create unnecessary storage duplication.

### Decision

Use **structural sharing of immutable events**.

- A child branch references its parent branch.
- A child branch records the exact event from which it was forked.
- Historical events are shared rather than copied.
- New events are appended to the child branch's independent future.
- The original branch's history remains unchanged.

### Branch Relationships

A root branch has:

- `parent_branch_id = NULL`
- `fork_event_id = NULL`

A child branch has:

- `parent_branch_id = NOT NULL`
- `fork_event_id = NOT NULL`

A database CHECK constraint enforces this relationship.

### Consequences

- Shared history is stored only once.
- Branches can develop independent execution futures.
- Historical reconstruction requires following event ancestry.
- Event immutability is essential for safe structural sharing.
- Application-level validation must ensure that a fork event belongs to the ancestry of the specified parent branch.

---

## ADR-003: Relational Integrity Across Execution Runs

**Status:** Accepted

### Context

A run can contain multiple branches. A branch must never accidentally reference a parent branch belonging to another run.

Similarly, execution events must not reference branches or parent events belonging to another run.

### Decision

Use PostgreSQL foreign keys and composite uniqueness constraints.

- `branch_id` is the primary key of the branches table.
- `UNIQUE(run_id, branch_id)` provides a valid composite foreign-key target.
- A composite foreign key on `(run_id, parent_branch_id)` ensures that a parent branch belongs to the same run.
- `run_id` references the runs table.
- Execution events reference branches through `(run_id, branch_id)`.
- Parent events are referenced through `(run_id, parent_event_id)`.
- Branch fork and head events are referenced through `(run_id, event_id)`.

### Consequences

- Cross-run branch and event references are rejected by PostgreSQL.
- Referential integrity is enforced at the database layer.
- Invalid relationships cannot be introduced through an alternative application or direct SQL writer, provided they violate these constraints.

---

## ADR-004: Database Constraints for Execution Integrity

**Status:** Accepted

### Context

Application-level validation alone is insufficient because multiple services or direct database clients may write data.

### Decision

Use PostgreSQL constraints to enforce essential data integrity.

Implemented in V001:

- UUID primary key for each run.
- Automatically generated UUID using `gen_random_uuid()`.
- NOT NULL constraint on task description.
- Default run status of `CREATED`.
- CHECK constraint restricting valid run statuses.

Implemented in V002:

- UUID primary key for each branch.
- Foreign key linking branches to runs.
- Composite foreign key for same-run parent relationships.
- CHECK constraint enforcing root/child branch consistency.

Implemented in V003:

- UUID primary key for each execution event.
- Composite uniqueness on `(run_id, event_id)` for
