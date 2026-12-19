CREATE TABLE branches (
    branch_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    run_id UUID NOT NULL,

    parent_branch_id UUID,
    fork_event_id UUID,
    head_event_id UUID,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (run_id, branch_id),

    FOREIGN KEY (run_id)
        REFERENCES runs(run_id),

    FOREIGN KEY (run_id, parent_branch_id)
        REFERENCES branches(run_id, branch_id),

    CHECK (
        (parent_branch_id IS NULL AND fork_event_id IS NULL)
        OR
        (parent_branch_id IS NOT NULL AND fork_event_id IS NOT NULL)
    )
);