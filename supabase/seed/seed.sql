-- Reference data only: areas, prompts and interview questions. Safe to re-run.
-- Fake members for dev and staging come from scripts/fake_city.py.
--
-- Area centroids are approximate. The travel matrix below is an ESTIMATE from
-- straight-line distance so local matching works; import real Ola Maps or
-- Google Routes times before launch (plan section 7). Extend each city to
-- 40-60 areas at the same time.

insert into public.areas (city_code, name, centroid)
select city, name,
       extensions.st_setsrid(extensions.st_makepoint(lng, lat), 4326)::extensions.geography
from (values
  ('blr', 'Indiranagar', 12.9719, 77.6412),
  ('blr', 'Koramangala', 12.9352, 77.6245),
  ('blr', 'HSR Layout', 12.9116, 77.6474),
  ('blr', 'Whitefield', 12.9698, 77.7500),
  ('blr', 'Jayanagar', 12.9308, 77.5838),
  ('blr', 'JP Nagar', 12.9063, 77.5857),
  ('blr', 'Marathahalli', 12.9569, 77.7011),
  ('blr', 'Bellandur', 12.9260, 77.6762),
  ('blr', 'Sarjapur Road', 12.9100, 77.6850),
  ('blr', 'Electronic City', 12.8452, 77.6602),
  ('blr', 'BTM Layout', 12.9166, 77.6101),
  ('blr', 'MG Road', 12.9756, 77.6050),
  ('blr', 'Frazer Town', 12.9985, 77.6126),
  ('blr', 'Malleshwaram', 13.0031, 77.5643),
  ('blr', 'Rajajinagar', 12.9915, 77.5551),
  ('blr', 'Banashankari', 12.9255, 77.5468),
  ('blr', 'Hebbal', 13.0358, 77.5970),
  ('blr', 'Yelahanka', 13.1007, 77.5963),
  ('pnq', 'Koregaon Park', 18.5362, 73.8940),
  ('pnq', 'Kalyani Nagar', 18.5463, 73.9033),
  ('pnq', 'Viman Nagar', 18.5679, 73.9143),
  ('pnq', 'Kharadi', 18.5515, 73.9348),
  ('pnq', 'Hadapsar', 18.5089, 73.9260),
  ('pnq', 'Camp', 18.5132, 73.8770),
  ('pnq', 'Shivajinagar', 18.5308, 73.8475),
  ('pnq', 'Deccan Gymkhana', 18.5167, 73.8414),
  ('pnq', 'Kothrud', 18.5074, 73.8077),
  ('pnq', 'Karve Nagar', 18.4895, 73.8197),
  ('pnq', 'Bavdhan', 18.5159, 73.7814),
  ('pnq', 'Aundh', 18.5580, 73.8075),
  ('pnq', 'Baner', 18.5590, 73.7868),
  ('pnq', 'Wakad', 18.5975, 73.7700),
  ('pnq', 'Hinjawadi', 18.5913, 73.7389),
  ('pnq', 'Pimple Saudagar', 18.5989, 73.7986),
  ('pnq', 'Kondhwa', 18.4771, 73.8907)
) as v(city, name, lat, lng)
on conflict (city_code, name) do nothing;

insert into public.area_travel_minutes (from_area, to_area, minutes)
select a.id, b.id,
       case when a.id = b.id then 10
            else least(300, round(12 + extensions.st_distance(a.centroid, b.centroid) / 1000 * 3.4))
       end
from public.areas a
join public.areas b on b.city_code = a.city_code
on conflict (from_area, to_area) do nothing;

insert into public.prompts (id, question, category, sort) values
  ('sunday_looks_like', 'A good Sunday looks like', 'life', 10),
  ('known_for', 'Friends know me for', 'you', 20),
  ('small_joy', 'A small thing that makes my day', 'you', 30),
  ('looking_for', 'I''m looking for someone who', 'us', 40),
  ('green_flag', 'A green flag I look for', 'us', 50),
  ('first_date', 'My kind of first date', 'us', 60),
  ('learning', 'Something I''m learning right now', 'you', 70),
  ('comfort_food', 'My comfort food order', 'life', 80),
  ('trip', 'The trip I still talk about', 'life', 90),
  ('ritual', 'A weekend ritual I won''t skip', 'life', 100),
  ('opinion', 'A harmless opinion I will defend', 'you', 110),
  ('family_says', 'My family would say I''m', 'you', 120)
on conflict (id) do nothing;

-- Options with an "ordinal" are ordered scales (adjacent answers score 0.5).
-- "any": true marks an answer that sits halfway with everything.
insert into public.interview_questions (id, kind, question, options, feature, sort) values
  ('marriage_timeline', 'single', 'If it''s the right person, when would you want to marry?',
   '[{"id":"within_1y","label":"Within a year","ordinal":1},{"id":"1_2y","label":"In 1 to 2 years","ordinal":2},{"id":"3y_plus","label":"In 3 years or more","ordinal":3},{"id":"open","label":"I''m open","any":true}]',
   'values.timeline', 10),
  ('family_involvement', 'single', 'How involved is your family in who you choose?',
   '[{"id":"little","label":"It''s my call","ordinal":1},{"id":"consulted","label":"I''ll ask them","ordinal":2},{"id":"closely","label":"We decide together","ordinal":3}]',
   'values.family', 20),
  ('religion_importance', 'single', 'How much does religion shape your life?',
   '[{"id":"not_at_all","label":"Not much","ordinal":1},{"id":"somewhat","label":"Somewhat","ordinal":2},{"id":"very","label":"A lot","ordinal":3}]',
   'values.religion_importance', 30),
  ('live_in_5y', 'single', 'Where do you see yourself living in five years?',
   '[{"id":"this_city","label":"This city"},{"id":"other_india","label":"Elsewhere in India"},{"id":"abroad","label":"Abroad"},{"id":"flexible","label":"Flexible","any":true}]',
   'values.location', 40),
  ('weekend_style', 'multi', 'Pick what your weekends usually hold.',
   '[{"id":"run_sport","label":"Runs or sport"},{"id":"cafes","label":"Cafés"},{"id":"live_music","label":"Live music"},{"id":"treks","label":"Treks and drives"},{"id":"cooking","label":"Cooking"},{"id":"reading","label":"Reading"},{"id":"family","label":"Family time"},{"id":"nights_out","label":"Nights out"},{"id":"gaming","label":"Games"},{"id":"arts","label":"Art and theatre"},{"id":"slow","label":"Slow mornings"},{"id":"volunteering","label":"Volunteering"}]',
   'lifestyle.weekend', 50),
  ('fitness', 'single', 'How often do you work out or play something?',
   '[{"id":"rarely","label":"Rarely","ordinal":1},{"id":"sometimes","label":"Sometimes","ordinal":2},{"id":"often","label":"Most days","ordinal":3}]',
   'lifestyle.fitness', 60),
  ('work_hours', 'single', 'What are your work hours like?',
   '[{"id":"regular","label":"Regular","ordinal":1},{"id":"long","label":"Long","ordinal":2},{"id":"flexible","label":"Flexible","any":true}]',
   'lifestyle.work_hours', 70),
  ('social_energy', 'scale', 'Being around lots of people gives me energy.', null,
   'lifestyle.social', 80),
  ('planning_style', 'single', 'Weekend plans: made on Monday or on Saturday?',
   '[{"id":"planned","label":"Planned ahead","ordinal":1},{"id":"mix","label":"A bit of both","ordinal":2},{"id":"spontaneous","label":"On the day","ordinal":3}]',
   'lifestyle.planning', 90),
  ('disagreements', 'single', 'When something bothers you, you usually',
   '[{"id":"talk_now","label":"Talk right away","ordinal":1},{"id":"think_first","label":"Think, then talk","ordinal":2},{"id":"let_pass","label":"Let small things pass","ordinal":3}]',
   'lifestyle.conflict', 100),
  ('written_week', 'written', 'What does a good week look like for you, outside work?', null,
   'written.week', 110),
  ('written_partner', 'written', 'What are you looking for in a partner, and what can they count on you for?', null,
   'written.partner', 120),
  ('written_care', 'written', 'Tell us about something you care a lot about right now.', null,
   'written.care', 130)
on conflict (id) do nothing;
