{{ config(materialized='incremental', unique_key='username', schema='gold') }}

select
    username,
    first_name,
    last_name,
    country,
    state,
    city,
    primary_social_link,
    niche_primary,
    niche_secondary,
    follower_count,
    impressions_visibility,
    gender,
    price_usd,
    estimated_roi,
    email,
    phone_number,
    profile_picture,
    top_collaboration,
    other_social_media,
    bio_data,
    age,
    age_group,
    mention,
    hashtags,
    analyzed_date,
    source_updated_at,
    '{{ var("pipeline_version") }}' as pipeline_version,
    current_timestamp as dbt_loaded_at
from {{ ref('int_creator_enriched') }}
{% if is_incremental() %}
where source_updated_at >= (select coalesce(max(source_updated_at), '1900-01-01') from {{ this }})
{% endif %}
