# TraceBranch — Event Contract

## 1. Purpose

This document defines the structure and semantics of events persisted by TraceBranch.

The event contract provides a common representation of execution occurrences across:

- Java control plane.
- Python agent worker.
- MCP tool server.
- Approval workflows.
- Event persistence and projections.
- Dashboard and observability components.

The contract separates the event envelope, which contains common metadata, from the event payload, which contains event-specific information.

**Status:** Initial contract draft. Event names and payloads will be finalized incrementally as runtime features are implemented.

## 2. Event Envelope

Every persisted execution event follows a common envelope.

### Database representation

| Field             | Type              | Responsibility                                |
| ----------------- | ----------------- | --------------------------------------------- |
| `event_id`        | UUID              | Globally identifies the event                 |
| `run_id`          | UUID              | Identifies the execution run                  |
| `branch_id`       | UUID              | Identifies the branch that authored the event |
| `parent_event_id` | UUID, nullable    | Immediate predecessor in event ancestry       |
| `branch_sequence` | BIGINT            | Local sequence within the authoring branch    |
| `step_number`     | INTEGER, nullable | Logical agent step                            |
| `event_type`      | VARCHAR(100)      | Event classification                          |
| `event_payload`   | JSONB             | Event-specific data                           |
| `schema_version`  | SMALLINT          | Payload schema version                        |
| `created_at`      | TIMESTAMPTZ       | Event creation timestamp                      |

### Conceptual event envelope

```json
{
  "event_id": "event-uuid",
  "run_id": "run-uuid",
  "branch_id": "branch-uuid",
  "parent_event_id": "parent-event-uuid",
  "branch_sequence": 4,
  "step_number": 2,
  "event_type": "TOOL_EXECUTION_COMPLETED",
  "event_payload": {
    "tool_name": "read_file",
    "status": "SUCCEEDED"
  },
  "schema_version": 1,
  "created_at": "2026-12-26T12:00:00Z"
}
```

The UUID values above are illustrative placeholders, not valid database identifiers.

## 3. Envelope Field Semantics

### event_id

Uniquely identifies an event.

The database generates this identifier using `gen_random_uuid()` by default unless the application supplies one.

### run_id

Identifies the run to which the event belongs.

All events in a branch ancestry must belong to the same run.

### branch_id

Identifies the branch that authored the event.

Inherited events retain their original `branch_id`; they are not reassigned to the child branch.

### parent_event_id

Identifies the immediate predecessor of the event.

For a root branch's first event, this is NULL.

For the first event of a child branch, it points to the fork event.

### branch_sequence

Provides ordering among events authored by the same branch.

The first event authored by a branch has sequence 1.

It does not represent the complete chronological position across inherited history.

### step_number

Groups events into logical agent steps.

It may be NULL for events that are not associated with a particular agent step.

### event_type

Identifies what happened.

Event types use a consistent uppercase naming convention.

### event_payload

Contains the event-specific data in JSONB format.

The payload must be structured and must not be used as an uncontrolled dumping ground for arbitrary model responses or sensitive information.

### schema_version

Identifies the version of the event payload structure.

The initial default is version 1.

### created_at

Records the event creation timestamp.

It is useful for diagnostics and observability, but event ancestry is determined through parent references.

## 4. Proposed Event Categories

The following categories establish the initial vocabulary.

These are proposed event types, not a claim that every corresponding runtime feature has been implemented.

### 4.1 Run Lifecycle

| Event type      | Meaning                          |
| --------------- | -------------------------------- |
| `RUN_CREATED`   | A new execution run was created  |
| `RUN_STARTED`   | Execution began                  |
| `RUN_COMPLETED` | Execution completed successfully |
| `RUN_FAILED`    | Execution failed                 |
| `RUN_CANCELLED` | Execution was cancelled          |

### 4.2 Branch Lifecycle

| Event type         | Meaning                                            |
| ------------------ | -------------------------------------------------- |
| `BRANCH_CREATED`   | A new branch was created                           |
| `BRANCH_FORKED`    | A child branch was created from a historical event |
| `BRANCH_COMPLETED` | Branch execution completed                         |
| `BRANCH_FAILED`    | Branch execution failed                            |

### 4.3 Agent Lifecycle

| Event type                | Meaning                                 |
| ------------------------- | --------------------------------------- |
| `AGENT_STEP_STARTED`      | An agent step began                     |
| `MODEL_REQUESTED`         | A model inference request was initiated |
| `MODEL_RESPONSE_RECEIVED` | A model response was received           |
| `AGENT_STEP_COMPLETED`    | An agent step completed                 |
| `AGENT_STEP_FAILED`       | An agent step failed                    |

### 4.4 Tool Execution

| Event type                 | Meaning                                    |
| -------------------------- | ------------------------------------------ |
| `TOOL_CALL_REQUESTED`      | Agent proposed a tool call                 |
| `TOOL_EXECUTION_STARTED`   | Tool execution began                       |
| `TOOL_EXECUTION_COMPLETED` | Tool execution succeeded                   |
| `TOOL_EXECUTION_FAILED`    | Tool execution failed                      |
| `TOOL_OUTCOME_UNKNOWN`     | Execution outcome could not be established |

### 4.5 Human Approval

| Event type           | Meaning                      |
| -------------------- | ---------------------------- |
| `APPROVAL_REQUESTED` | Human approval was requested |
| `APPROVAL_GRANTED`   | Approval was granted         |
| `APPROVAL_REJECTED`  | Approval was rejected        |
| `APPROVAL_EXPIRED`   | Approval expired             |

### 4.6 Recovery and Compensation

| Event type                 | Meaning                             |
| -------------------------- | ----------------------------------- |
| `RECONCILIATION_STARTED`   | Outcome reconciliation began        |
| `RECONCILIATION_COMPLETED` | Outcome reconciliation completed    |
| `COMPENSATION_REQUESTED`   | A compensating action was requested |
| `COMPENSATION_COMPLETED`   | Compensation succeeded              |
| `COMPENSATION_FAILED`      | Compensation failed                 |

The final event catalogue will be maintained as these capabilities are implemented.

## 5. Payload Design

Payloads should contain only the information necessary to understand the recorded occurrence.

Each event type has its own payload contract.

### Example 1: RUN_CREATED

```json
{
  "task_description": "Investigate payment calculation bug",
  "requested_by": "user",
  "initial_branch_id": "branch-uuid"
}
```

### Example 2: MODEL_RESPONSE_RECEIVED

```json
{
  "provider": "gemini",
  "model": "configured-model",
  "finish_reason": "STOP",
  "input_tokens": 1200,
  "output_tokens": 250,
  "latency_ms": 1800
}
```

### Example 3: TOOL_CALL_REQUESTED

```json
{
  "tool_name": "write_file",
  "tool_classification": "WRITE",
  "arguments": {
    "path": "src/PaymentService.java"
  },
  "idempotency_key": "operation-key",
  "requires_approval": true
}
```

Sensitive file contents, credentials and unmasked personal information should not be placed in event payloads without an explicit security policy.

### Example 4: TOOL_EXECUTION_COMPLETED

```json
{
  "tool_name": "read_file",
  "execution_id": "execution-uuid",
  "status": "SUCCEEDED",
  "result_summary": "File read successfully",
  "duration_ms": 42
}
```

### Example 5: APPROVAL_REJECTED

```json
{
  "approval_id": "approval-uuid",
  "operation_id": "operation-uuid",
  "decision": "REJECTED",
  "reason": "Modification was not approved"
}
```

These payloads illustrate the intended structure. Their final required fields and validation rules will be defined alongside implementation.

## 6. Commands Versus Events

TraceBranch distinguishes commands from events.

### Command

A command represents an intention or request to perform an operation.

Examples:

- Create a run.
- Start an agent step.
- Execute a tool.
- Approve an operation.
- Fork a branch.

A command may be rejected or fail validation.

### Event

An event records a fact that has occurred.

Examples:

- Run created.
- Agent step started.
- Tool execution completed.
- Approval rejected.
- Branch created.

A requested operation must not be recorded as successfully completed merely because it was requested.

Example:

```text
TOOL_CALL_REQUESTED
        |
        v
TOOL_EXECUTION_STARTED
        |
        v
TOOL_EXECUTION_COMPLETED
```

If execution fails, the appropriate failure or unknown-outcome event is recorded instead.

## 7. Event Persistence Rules

The following rules govern event persistence.

1. Every event must have a valid run and branch.
2. Parent events must belong to the same run.
3. Event IDs must be unique.
4. Branch-local sequence numbers must be unique and positive.
5. Event payloads must be valid structured JSON.
6. Event schema versions must be explicitly defined.
7. Events must be appended through the controlled persistence path.
8. Event insertion and branch-head advancement must occur atomically.
9. Committed events must not be silently rewritten.
10. Sensitive information must be handled according to the privacy policy.

The database currently enforces several of these rules through primary keys, foreign keys, uniqueness and CHECK constraints. Others require application-level validation and database immutability controls.

## 8. Event Append Semantics

An event append follows this transaction:

```text
BEGIN
   |
   v
LOCK BRANCH ROW
   |
   v
READ CURRENT HEAD
   |
   v
VALIDATE EVENT
   |
   v
INSERT EVENT
   |
   v
UPDATE BRANCH HEAD
   |
   v
COMMIT
```

If any operation fails, the transaction is rolled back.

The control plane will implement this operation.

## 9. Event Schema Evolution

The `schema_version` field supports evolution of event payload structures.

When a payload structure changes:

- The new schema version must be identified.
- Existing event payloads must remain interpretable.
- Consumers must handle supported schema versions.
- Compatibility or upcasting rules must be documented.
- Historical events must not be modified merely to match a newer schema.

A formal event upcasting and compatibility strategy remains to be implemented.

## 10. Unknown Outcomes and Side Effects

A tool timeout does not necessarily mean the operation failed.

For example:

```text
TOOL_EXECUTION_STARTED
        |
        v
External operation succeeds
        |
        v
Worker crashes before recording result
```

The runtime may not know whether the operation succeeded.

The correct response is to reconcile the operation using its execution identifier, idempotency key or external provider state before retrying.

The event contract must preserve the distinction between:

- Failed execution.
- Successful execution.
- Unknown execution outcome.
- Reconciled execution outcome.
- Compensated operation.

A new branch must never cause a committed external side effect to be repeated blindly.

## 11. Relationship to Other Documents

- `architecture.md`: explains the system components and their responsibilities.
- `event-model.md`: explains runs, branches, events and ancestry.
- `database-foundations.md`: documents PostgreSQL schema and verification.
- `DECISIONS.md`: records accepted architectural decisions.

This contract defines the common event representation used by the control plane, worker and persistence layer.

## 12. Implementation Status

Implemented:

- Event envelope columns in PostgreSQL V003.
- UUID event identifiers.
- Run and branch references.
- Parent-event references.
- Branch-local sequence.
- Event type and JSONB payload.
- Schema version field.
- Event ancestry reconstruction.

Not yet implemented:

- Complete event-type catalogue.
- Formal payload validation schemas.
- Event contract version compatibility rules.
- Event upcasting.
- Full command-to-event correlation.
- Database-enforced immutability.
- Production event publication and consumption workflows.

The contract will evolve with the implementation while preserving compatibility with previously persisted events.
