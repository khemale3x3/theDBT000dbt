{{ config(materialized='table', schema='bronze', alias='creator_jsonlprofiles') }}

select *
from {{ source('bronze', 'detailed_creator_profiles') }}
where id is not null
  and nullif(trim(coalesce(user_name, username)), '') is not null
