{{ config(materialized='table', schema='bronze', alias='creator_jsonlprofiles_extra') }}

-- The source is intentionally retained wide. This companion table preserves every
-- enriched, post-level, social, and operational column not required by the core
-- sanitize model, so no source attributes are discarded.
select *
from {{ source('bronze', 'detailed_creator_profiles') }}
where id is not null
  and nullif(trim(coalesce(user_name, username)), '') is not null
