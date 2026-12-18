# ADR-001: Event Store and Branching Architecture

**Date:** 2026-12-18

## Context

TraceBranch must preserve complete AI agent execution history and support deterministic branching and replay.

A run may contain multiple execution paths. When an agent forks from an earlier checkpoint, the original branch must remain unchanged, while the new branch reuses eligible historical events and creates its own future.

The system must also preserve side-effect correctness across branches.

## Options considered

### Option A: Copy historical events into every new branch

When a branch is created, copy all events up to the fork point into the new branch.

Advantages:

- Simpler branch-history queries.
- Self-contained branch histories.
- Easier initial implementation.

Disadvantages:

- Duplicates historical data.
- Increases storage requirements as branches grow.
- Makes shared event identity and consistency harder to manage.

### Option B: Shared immutable event history with branch references

Store events once. Each event references its predecessor. A branch maintains a pointer to its latest event and records its parent branch and fork point.

Advantages:

- Avoids copying shared history.
- Preserves immutable event identity.
- Supports nested branching.
- Makes branch creation inexpensive.

Disadvantages:

- Complete branch history requires ancestry traversal.
- History queries are more complex.
- Requires careful concurrency and ordering controls.

## Decision

Choose **Option B: Shared immutable, predecessor-linked event history with branch-specific head pointers.**

### Initial data model

1. `runs`: overall task and execution metadata.
2. `branches`: branch ancestry, fork point, current head, status and version.
3. `execution_events`: append-only event records containing event ID, branch ID, predecessor event ID, branch sequence, logical step number, event type and JSONB payload.
4. `side_effect_operations`: globally tracked operation identities, idempotency keys, request hashes, external references and operation status.

### Branch representation

- Every event references its predecessor through `parent_event_id`.
- Every branch maintains a `head_event_id`.
- A child branch records its `parent_branch_id` and `forked_from_event_id`.
- A new branch initially points to the existing fork event.
- New events are appended to the child branch without modifying shared historical events.
- Branch histories remain independent after the fork.

### Concurrency

- Serialize concurrent appends to the same branch using database transactions and branch-row locking, or an equivalent optimistic concurrency mechanism.
- Maintain unique branch-local sequence numbers.
- Protect external side effects using operation identities and idempotency across branches.

### Replay eligibility

Historical events are not automatically considered safe to reuse.

- Successful READ results may be reused subject to freshness and validity checks.
- Failed operations are not treated as successful results.
- Committed WRITEs must not be executed again.
- Unknown WRITE outcomes require reconciliation before retrying.
- Compensation is a separate business operation and must not erase original history.

## Consequences

Positive:

- Efficient branch creation without copying historical events.
- Immutable and auditable execution history.
- Clear separation between branch history and external side-effect identity.
- Foundation for deterministic replay and failure recovery.

Trade-offs:

- More complex history reconstruction.
- Additional concurrency controls.
- Potential need for snapshots and materialized projections as execution histories grow.

## Future implementation considerations

- PostgreSQL recursive CTEs for ancestry traversal.
- Indexing event IDs, predecessor IDs and branch sequences.
- Snapshots/materialized projections for faster state reconstruction.
- Integration tests for concurrent appends and cross-branch idempotency.
