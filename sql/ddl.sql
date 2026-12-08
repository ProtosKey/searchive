CREATE TYPE theme_type AS ENUM ('system', 'light', 'dark');
CREATE TYPE system_role_type AS ENUM ('user', 'admin', 'moderator');
CREATE TYPE role_type AS ENUM ('viewer', 'comment', 'redactor', 'admin');
CREATE TYPE invitation_status AS ENUM ('pending', 'accepted', 'declined', 'expired');
CREATE TYPE project_type AS ENUM ('private', 'public');
CREATE TYPE lock_status AS ENUM ('active', 'released', 'expired');
CREATE TYPE reason_type AS ENUM ('spam', 'harassment', 'inappropriate', 'illegal', 'violence', 'other');
CREATE TYPE abuse_report_status AS ENUM ('pending', 'reviewing', 'closed');
CREATE TYPE upload_status AS ENUM ('pending', 'uploaded', 'completed', 'failed', 'expired');
CREATE TYPE job_status AS ENUM ('pending', 'acquired', 'done', 'failed');
CREATE TYPE report_decision AS ENUM ('dismissed', 'action_taken', 'overturned');
CREATE TYPE moderation_action AS ENUM ('content_removed', 'content_restored', 'author_warned', 'author_banned', 'reporter_warned');

CREATE TABLE settings (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    theme theme_type NOT NULL DEFAULT 'system',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE app_user (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    username TEXT NOT NULL UNIQUE,
    password_hash TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    first_name TEXT,
    second_name TEXT,
    system_role system_role_type NOT NULL DEFAULT 'user',
    is_disabled BOOLEAN NOT NULL DEFAULT FALSE,
    settings_id BIGINT REFERENCES settings (id) ON DELETE SET NULL
);

CREATE TABLE project (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name TEXT NOT NULL,
    description TEXT,
    owner_id BIGINT NOT NULL REFERENCES app_user (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    project_type project_type NOT NULL DEFAULT 'private'
);

CREATE TABLE project_invitation (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL REFERENCES project (id) ON DELETE CASCADE,
    inviter_id BIGINT REFERENCES app_user (id) ON DELETE SET NULL,
    invitee_id BIGINT NOT NULL REFERENCES app_user (id) ON DELETE CASCADE,
    role role_type NOT NULL DEFAULT 'viewer',
    status invitation_status NOT NULL DEFAULT 'pending',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at TIMESTAMPTZ
);

CREATE TABLE quota (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id BIGINT NOT NULL REFERENCES app_user (id) ON DELETE CASCADE,
    capacity BIGINT NOT NULL,
    expires_at TIMESTAMPTZ
);

CREATE TABLE file_node (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL REFERENCES project (id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    trashed_at TIMESTAMPTZ,
    parent BIGINT REFERENCES file_node (id) ON DELETE CASCADE DEFAULT NULL
);

CREATE TABLE roles_in_node (
    node_id BIGINT NOT NULL REFERENCES file_node (id) ON DELETE CASCADE,
    user_id BIGINT NOT NULL REFERENCES app_user (id) ON DELETE CASCADE,
    role_type role_type NOT NULL DEFAULT 'viewer',
    joined_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (node_id, user_id)
);

CREATE TABLE activity_log (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT REFERENCES project (id) ON DELETE SET NULL,
    file_id BIGINT REFERENCES file_node (id) ON DELETE SET NULL,
    user_id BIGINT REFERENCES app_user (id) ON DELETE SET NULL,
    action TEXT NOT NULL,
    details JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE file_lock (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    file_id BIGINT NOT NULL REFERENCES file_node (id) ON DELETE CASCADE,
    locked_by BIGINT NOT NULL REFERENCES app_user (id) ON DELETE CASCADE,
    status lock_status NOT NULL DEFAULT 'active', -- надо ли?
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at TIMESTAMPTZ
);

CREATE TABLE snapshot (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    file_id BIGINT NOT NULL REFERENCES file_node (id) ON DELETE CASCADE,
    version INT NOT NULL,
    size BIGINT NOT NULL,
    object_key TEXT NOT NULL,
    hash TEXT NOT NULL,
    modified_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    modified_by BIGINT REFERENCES app_user (id) ON DELETE SET NULL
);

CREATE TABLE file_comment (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    snapshot_id BIGINT NOT NULL REFERENCES snapshot (id) ON DELETE CASCADE,
    file_id BIGINT REFERENCES file_node (id) ON DELETE CASCADE,
    author_id BIGINT REFERENCES app_user (id) ON DELETE SET NULL,
    content TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE abuse_report (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    file_id BIGINT REFERENCES file_node (id) ON DELETE SET NULL,
    snapshot_id BIGINT REFERENCES snapshot (id) ON DELETE SET NULL,
    reporter_id BIGINT REFERENCES app_user (id) ON DELETE SET NULL,
    reason reason_type NOT NULL DEFAULT 'other',
    status abuse_report_status NOT NULL DEFAULT 'pending',
    moderator_id BIGINT REFERENCES app_user (id) ON DELETE SET NULL DEFAULT NULL,
    appeal_text TEXT,
    appealed_at TIMESTAMPTZ,
    decision report_decision,
    resolution_actions moderation_action[] NOT NULL DEFAULT '{}',
    resolution TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    resolved_at TIMESTAMPTZ,
    CHECK ((status = 'closed') = (decision IS NOT NULL)),
    CHECK (decision <> 'dismissed' OR cardinality(resolution_actions) = 0),
    CHECK (decision <> 'action_taken' OR cardinality(resolution_actions) > 0),
    CHECK (NOT (resolution_actions @> ARRAY['author_warned', 'author_banned']::moderation_action[]))
);

CREATE TABLE ticket (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    target_file_id BIGINT REFERENCES file_node (id) ON DELETE SET NULL,
    project_id BIGINT NOT NULL REFERENCES project (id) ON DELETE CASCADE,
    user_id BIGINT NOT NULL REFERENCES app_user (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at TIMESTAMPTZ NOT NULL,
    status upload_status NOT NULL DEFAULT 'pending',
    object_key TEXT NOT NULL UNIQUE,
    size BIGINT NOT NULL,
    hash CHAR(64) NOT NULL,
    file_name TEXT NOT NULL,
    completed_at TIMESTAMPTZ,
    CHECK (size > 0),
    CHECK ((status = 'completed') = (completed_at IS NOT NULL))
);

CREATE TABLE file_content (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    snapshot_id BIGINT NOT NULL REFERENCES snapshot (id) ON DELETE CASCADE,
    extracted_text  TEXT,
    tags            TEXT[],
    search_vector   TSVECTOR GENERATED ALWAYS AS (
                        to_tsvector('simple',
                            coalesce(extracted_text, '') || ' ')
                    ) STORED,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE processing_job (
    id              BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    snapshot_id     BIGINT NOT NULL REFERENCES snapshot (id) ON DELETE CASCADE,
    status          job_status NOT NULL DEFAULT 'pending',
    error_message   TEXT,
    acquired_at     TIMESTAMPTZ,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
