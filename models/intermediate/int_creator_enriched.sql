{{ config(materialized='table') }}

with creators as (
    select * from {{ ref('stg_creators') }}
), normalized as (
    select
        creator_username as username,
        initcap(nullif(regexp_replace(coalesce(first_name, ''), '[0-9@_.]', '', 'g'), '')) as first_name,
        nullif(trim(last_name), '') as last_name,
        nullif(trim(coalesce(country, address_country, primary_location_name)), '') as country_raw,
        nullif(trim(coalesce(state, address_state)), '') as state_raw,
        nullif(trim(coalesce(city, address_city, city_name)), '') as city_raw,
        nullif(trim(coalesce(primary_social_link, external_url)), '') as primary_social_link,
        nullif(trim(coalesce(primary_niche, category, creator_type)), '') as niche_primary,
        follower_count::bigint as follower_count,
        nullif(trim(impressions_visibility), '') as impressions_visibility,
        nullif(trim(gender), '') as gender,
        coalesce(price_usd, price_15s_usd, {{ var('default_price_usd') }})::numeric as price_usd,
        nullif(trim(estimated_roi), '') as estimated_roi,
        nullif(trim(email), '') as email,
        nullif(trim(phone_number), '') as phone_number,
        nullif(trim(profile_picture_url), '') as profile_picture,
        nullif(trim(top_collaboration), '') as top_collaboration,
        nullif(trim(niche_secondary), '') as niche_secondary,
        other_social_media,
        bio_data,
        age,
        age_group,
        mention,
        hashtags,
        analyzed_date,
        coalesce(updated_at, created_at, current_timestamp) as source_updated_at
    from creators
)
select
    *,
    coalesce(nullif(upper(country_raw), ''), '{{ var("default_country") }}') as country,
    nullif(upper(state_raw), '') as state,
    nullif(initcap(city_raw), '') as city
from normalized
