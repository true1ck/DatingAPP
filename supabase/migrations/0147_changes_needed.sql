-- A reviewer's note often asks for more than one change.
update public.notification_templates set title = 'Changes needed'
where kind = 'profile_changes' and title = 'One thing to change';
