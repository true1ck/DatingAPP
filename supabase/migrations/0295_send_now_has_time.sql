-- "Send approved now" for a city of 10,000 took 7.6 of the 8 seconds the API
-- allows a staff call (load test, scripts/load), and over 8 when the database
-- was busy. The scheduled drop has no such limit. The API applies a function's
-- own setting to the call.
alter function public.admin_send_drop(uuid) set statement_timeout = '120s';
