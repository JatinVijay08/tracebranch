# TraceBranch — System Architecture

## 1. Overview

TraceBranch is a side-effect-aware AI agent execution runtime designed to investigate and resolve software engineering tasks while preserving durable execution history.

It combines an AI agent with a custom execution control plane responsible for:

- Managing execution lifecycle and state.
- Recording immutable execution events.
- Supporting branching and historical reconstruction.
- Controlling tool execution and external side effects.
- Enforcing human approval for sensitive operations.
- Recovering from failures without blindly repeating operations.
- Tracking execution cost, latency and reliability.

TraceBranch is designed as a self-hosted system. It will support cloud and local language model providers without delegating execution orchestration to LangChain or LangGraph.

## 2. Architectural Principles

### 2.1 Control plane owns execution state

The Java control plane is responsible for authoritative execution state, branch management, event persistence and safety decisions.

The Python worker performs agent reasoning and coordinates the execution of approved tools, but it must not independently redefine the authoritative run or branch state.

### 2.2 Event-sourced history

Every meaningful execution occurrence is recorded in an append-oriented event log.

The event log is the source of truth. Current state and read-optimized views are derived from recorded events.

### 2.3 Side-effect awareness

Every tool is classified according to its effect:

- READ: observes or retrieves information without intentionally changing external state.
- WRITE: changes files, systems, records or external resources.

WRITE operations may require approval, idempotency protection, reconciliation or compensation.

### 2.4 Explicit recovery

A failed execution must not automatically cause every previous operation to execute again.

TraceBranch distinguishes between:

- Safe observations that may be reused.
- Operations that can be retried safely.
- Operations whose outcomes are unknown.
- Committed side effects that must not be repeated.
- Operations that may require compensation.

### 2.5 Custom orchestration

The agent loop, execution history, branching and tool dispatch are implemented as TraceBranch components.

LLM providers supply reasoning and structured tool-call proposals. They do not own execution control.

## 3. High-Level Architecture

```text
                 Developer / User
                        |
                        v
              React Dashboard
              (Execution UI)
                        |
                  REST / SSE
                        |
                        v
             Java Spring Boot
                Control Plane
                        |
          +-------------+-------------+
          |             |             |
          v             v             v
      Run / Branch   Event Store   Approval /
      Management     PostgreSQL   Safety Gate
          |             |             |
          +-------------+-------------+
                        |
                  Worker Dispatch
                        |
                        v
                Python Agent Worker
                     FastAPI
                        |
              Think → Act → Observe
                        |
              +---------+---------+
              |         |         |
              v         v         v
           Gemini    Ollama    MCP Server
                                |
                         Controlled Tools
                                |
                     Files / Git / Tests /
                     External Integrations
```

This is the intended logical architecture. Individual components will be implemented incrementally.

## 4. Core Components

### 4.1 Java Control Plane

**Technology:** Java 21, Spring Boot 3.4+

The control plane is the authoritative coordinator of execution.

Responsibilities:

- Create and manage runs.
- Create, fork and manage branches.
- Validate execution state transitions.
- Persist and retrieve execution events.
- Provide transactional event append operations.
- Enforce idempotency and concurrency rules.
- Coordinate human approval.
- Manage recovery and reconciliation.
- Expose REST APIs and Server-Sent Events (SSE).
- Publish operational telemetry.

The control plane owns the authoritative run and branch state.

### 4.2 Python Agent Worker

**Technology:** Python 3.12, FastAPI

The worker executes the agent reasoning loop.

Responsibilities:

- Receive an assigned execution task.
- Build context from the available execution history.
- Query the selected LLM provider.
- Parse and validate structured tool-call proposals.
- Request tool execution through controlled interfaces.
- Observe tool results.
- Continue, pause or terminate the reasoning loop.
- Report execution outcomes to the control plane.

The initial agent loop follows:

```text
THINK
  |
  v
PROPOSE ACTION
  |
  v
VALIDATE ACTION
  |
  v
EXECUTE APPROVED TOOL
  |
  v
OBS
```
