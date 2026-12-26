# TraceBranch — Event Model

## 1. Purpose

This document defines how TraceBranch represents execution history.

The event model must support:

- Durable execution history.
- Multiple execution branches.
- Shared historical prefixes.
- Reconstruction of previous execution states.
- Recovery after failures.
- Human intervention.
- Safe retries and alternative execution paths.

TraceBranch uses an event-sourced model in which recorded events are the source of truth.

## 2. Core Concepts

### 2.1 Run

A run represents one user-requested execution task.

Example:

```text
Run:
"Investigate and fix the payment calculation bug"
```

A run contains one or more branches.

The `runs` table stores run-level metadata and lifecycle status.

### 2.2 Branch

A branch represents one possible execution path within a run.

A run begins with a root branch.

A child branch can be created from an earlier event in another branch.

Important fields:

- `branch_id`: identifies the branch.
- `run_id`: identifies the owning run.
- `parent_branch_id`: identifies the branch from which it was created.
- `fork_event_id`: identifies the exact event where it forked.
- `head_event_id`: identifies the latest event in its complete history.

### 2.3 Event

An event records a meaningful occurrence during execution.

Examples:

- Run created.
- Agent step started.
- Model response received.
- Tool execution started.
- Tool execution completed.
- Approval requested.
- Approval rejected.
- Branch created.
- Run completed.

Events represent facts that have occurred, not commands that someone merely intends to execute.

### 2.4 Agent Step

An agent step is a logical unit of agent work.

For example:

```text
Agent Step 4
  |
  +-- MODEL_REQUESTED
  |
  +-- MODEL_RESPONSE_RECEIVED
  |
  +-- TOOL_CALL_REQUESTED
  |
  +-- TOOL_EXECUTION_STARTED
  |
  +-- TOOL_EXECUTION_COMPLETED
```

One logical step can generate multiple events.

The `step_number` column groups events belonging to a logical step. It is nullable for events that do not belong to a particular agent step.

### 2.5 Event Ancestry

Every event can reference its immediate predecessor through `parent_event_id`.

This forms an ancestry chain.

The parent event may belong to a different branch when a child branch inherits history from its fork point.

## 3. Event Relationships

Example:

```text
Run R1
|
+-- Branch A (root)
|     |
|     A1
|      |
|     A2
|      |
|     A3
|      |
|     A4
|
+-- Branch B (child of A, forked at A2)
      |
      B1
       |
      B2
```

The event relationships are:

| Event | Authoring branch | Parent event |
| ----- | ---------------- | ------------ |
| A1    | A                | NULL         |
| A2    | A                | A1           |
| A3    | A                | A2           |
| A4    | A                | A3           |
| B1    | B                | A2           |
| B2    | B                | B1           |

Branch B's complete history is:

```text
A1 → A2 → B1 → B2
```

A3 and A4 belong to Branch A's future and must not appear in Branch B's inherited history.

This distinction is essential: a child branch inherits history only up to its fork event, not all future events of its parent branch.

## 4. Event Ordering

TraceBranch uses multiple identifiers and ordering concepts.

### event_id

Globally identifies an event.

### parent_event_id

Identifies the immediate predecessor in event ancestry.

### branch_sequence

Represents the event's local sequence within the branch that authored it.

Example:

| Event | Branch | Sequence |
| ----- | ------ | -------: |
| A1    | A      |        1 |
| A2    | A      |        2 |
| A3    | A      |        3 |
| B1    | B      |        1 |
| B2    | B      |        2 |

A child branch starts its own sequence at 1.

### step_number

Groups events that belong to the same logical agent step.

Multiple events may share the same step number.

### created_at

Records the event creation timestamp.

Timestamps are useful for observability but are not the authoritative mechanism for reconstructing ancestry.

## 5. Branch Head Semantics

`head_event_id` represents the latest event in the complete history of a branch.

### Root branch

A newly created root branch begins with:

```text
head_event_id = NULL
```

After its first event is appended, the head points to that event.

### Child branch

A newly created child branch initially uses its fork event as its head.

Example:

```text
Parent branch A:

A1 → A2 → A3

Child branch B forks at A2:

A1 → A2 → B1 → B2
```

When Branch B is created:

```text
B.parent_branch_id = A
B.fork_event_id    = A2
B.head_event_id    = A2
```

After appending B1:

```text
B.head_event_id = B1
```

After appending B2:

```text
B.head_event_id = B2
```

The inherited prefix remains unchanged.

## 6. Event-Sourced State Reconstruction

The event log is the source of truth.

Current state is derived by applying relevant events in order.

Conceptually:

```text
Initial State
     |
     v
Apply Event 1
     |
     v
Apply Event 2
     |
     v
Apply Event 3
     |
     v
Current State
```

Read-optimized projections may store derived state to avoid repeatedly processing long event histories.

Snapshots may later provide reconstruction checkpoints.

Neither projections nor snapshots replace the event log as the source of truth.

## 7. Branch Ancestry Reconstruction

TraceBranch reconstructs a branch's complete history by:

1. Reading the branch's `head_event_id`.
2. Retrieving the corresponding event.
3. Following `parent_event_id` backwards.
4. Repeating until the chain reaches a NULL parent.
5. Reversing the traversal order to obtain chronological history.

PostgreSQL recursive CTEs provide the initial implementation of this operation.

The recursive query must eventually include cycle protection and appropriate handling of malformed ancestry.

## 8. Event Immutability

Events are intended to be immutable once committed.

Historical corrections should be represented by additional events rather than modifying previous records.

This is important because branches share historical prefixes.

If a shared event were modified, every branch inheriting that event could observe a changed history.

The current database schema establishes the event relationships, but database-level protection against UPDATE and DELETE remains to be implemented.

## 9. Failure and Recovery Semantics

Event history must distinguish between:

### Failed operation

An operation is known to have failed.

The failure can be recorded, and the runtime can determine whether a retry is safe.

### Unknown outcome

An external operation may have succeeded, but the worker did not receive or persist its result.

The runtime must reconcile the operation before retrying.

### Committed side effect

An operation is known to have succeeded.

It must not be blindly repeated when creating an alternative execution path.

### Alternative branch

A child branch can explore a different execution future while retaining its shared historical prefix.

Committed external side effects remain real-world facts and cannot be undone merely by changing branches.

## 10. Event Model Invariants

The following rules guide implementation:

1. Every event belongs to one run and one authoring branch.
2. A branch belongs to exactly one run.
3. Parent events must belong to the same run.
4. A child branch must identify its parent branch and fork event.
5. A root branch must not identify a parent branch or fork event.
6. A child branch inherits only the parent's history up to its fork event.
7. Branch-local sequence numbers begin at 1.
8. Event ancestry is determined by parent references, not timestamps.
9. Committed events must not be silently rewritten.
10. A branch head advances only after a successful event append.

Database constraints enforce some of these invariants. Others require control-plane validation and transactional logic.

## 11. Future Extensions

The event model may be extended with:

- Explicit command and outcome correlation identifiers.
- Tool execution identifiers.
- Idempotency keys.
- Approval references.
- Compensation references for Saga workflows.
- Event causation and correlation identifiers.
- Snapshot and projection metadata.
- Event schema evolution policies.

These extensions should be introduced when their corresponding runtime capabilities are implemented.
