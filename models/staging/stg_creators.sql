{{ config(materialized='view') }}

with source_rows as (
    select * from {{ ref('creator_jsonlprofiles') }}
), ranked as (
    select
        source_rows.*,
        lower(trim(coalesce(user_name, username))) as creator_username,
        row_number() over (
            partition by lower(trim(coalesce(user_name, username)))
            order by coalesce(updated_at, created_at, current_timestamp) desc
        ) as record_rank
    from source_rows
    where nullif(trim(coalesce(user_name, username)), '') is not null
)
select * from ranked where record_rank = 1
