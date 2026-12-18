-- Permit a verified contextual offer continuation in the existing time cursor.
ALTER TABLE tycoon.time_pending DROP CONSTRAINT time_pending_kind_check;
ALTER TABLE tycoon.time_pending ADD CHECK(kind IN ('appointment','work_limit','resource_limit','world','host_offer'));
