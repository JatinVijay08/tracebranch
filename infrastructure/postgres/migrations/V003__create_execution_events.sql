CREATE TABLE execution_events (
    event_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    run_id UUID NOT NULL,
    branch_id UUID NOT NULL,
    parent_event_id UUID,

    branch_sequence BIGINT NOT NULL
        CHECK (branch_sequence > 0),

    step_number INTEGER
        CHECK (step_number > 0),

    event_type VARCHAR(100) NOT NULL,
    event_payload JSONB NOT NULL,

    schema_version SMALLINT NOT NULL DEFAULT 1,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (run_id, event_id),

    UNIQUE (branch_id, branch_sequence),

    FOREIGN KEY (run_id, branch_id)
        REFERENCES branches(run_id, branch_id),

    FOREIGN KEY (run_id, parent_event_id)
        REFERENCES execution_events(run_id, event_id),

    CHECK (
        parent_event_id IS NULL
        OR parent_event_id <> event_id
    )
);


ALTER TABLE branches
ADD CONSTRAINT fk_branch_fork_event
FOREIGN KEY (run_id, fork_event_id)
REFERENCES execution_events(run_id, event_id);

ALTER TABLE branches
ADD CONSTRAINT fk_branch_head_event
FOREIGN KEY (run_id, head_event_id)
REFERENCES execution_events(run_id, event_id);