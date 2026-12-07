-- supabase.sql ke baad ye run karo (sirf ek baar, warna naam duplicate ho jayenge)
create or replace function pg_temp.p(n text, par bigint) returns bigint language sql as $$
  insert into public.people(name, parent_id) values (n, par) returning id;
$$;

do $$
declare
  shiv bigint; girja bigint;
  ganesh bigint; umesh bigint; lambodar bigint; loknath bigint;
  x bigint;
begin
  shiv  := pg_temp.p('शिव कुमार लाला', null);
  girja := pg_temp.p('गिर्जा प्रसाद लाला', shiv);

  ganesh   := pg_temp.p('गणेश प्रसाद', girja);
  umesh    := pg_temp.p('उमेश', girja);
  lambodar := pg_temp.p('लम्बोदर प्रसाद', girja);
  loknath  := pg_temp.p('लोकनाथ', girja);

  -- गणेश प्रसाद
  x := pg_temp.p('कुंती देवी', ganesh);
  perform pg_temp.p('कविता', x);
  x := pg_temp.p('संयुक्ता देवी', ganesh);
  perform pg_temp.p('अरविंद', x);
  perform pg_temp.p('सुजीत', x);
  perform pg_temp.p('छोटी', x);

  -- उमेश
  perform pg_temp.p('रीता', umesh);
  perform pg_temp.p('सुनीता', umesh);
  perform pg_temp.p('सीता', umesh);
  perform pg_temp.p('गुड़िया', umesh);
  x := pg_temp.p('परमेश', umesh);
  perform pg_temp.p('गिन्नी', x); perform pg_temp.p('मिनी', x); perform pg_temp.p('टिंकी', x);
  x := pg_temp.p('नरेश', umesh);
  perform pg_temp.p('मिंटी', x); perform pg_temp.p('चंदन', x); perform pg_temp.p('खुशबू', x); perform pg_temp.p('छोटी', x);
  x := pg_temp.p('सुरेश', umesh);
  perform pg_temp.p('नंदू', x); perform pg_temp.p('वर्षा', x); perform pg_temp.p('मिठ्ठू', x);
  x := pg_temp.p('राकेश', umesh);
  perform pg_temp.p('लिट्टू', x); perform pg_temp.p('छोटू', x);
  x := pg_temp.p('दुर्गेश', umesh);
  perform pg_temp.p('जीत', x); perform pg_temp.p('जिया', x);

  -- लम्बोदर प्रसाद
  perform pg_temp.p('तारा', lambodar);
  perform pg_temp.p('माला', lambodar);
  x := pg_temp.p('जितेंद्र', lambodar);
  perform pg_temp.p('अनिमा', x); perform pg_temp.p('थैंकू', x); perform pg_temp.p('राजा', x); perform pg_temp.p('पूजा', x);
  x := pg_temp.p('सुनील', lambodar);
  perform pg_temp.p('बबली', x); perform pg_temp.p('लवली', x); perform pg_temp.p('डबली', x); perform pg_temp.p('दिवाकर', x);
  x := pg_temp.p('लक्ष्मी', lambodar);
  perform pg_temp.p('नेहा', x); perform pg_temp.p('गांधी', x);
  x := pg_temp.p('रंजन', lambodar);
  perform pg_temp.p('इलू', x); perform pg_temp.p('बुलबुल', x);
  perform pg_temp.p('मनोज', lambodar);

  -- लोकनाथ
  perform pg_temp.p('रेखा', loknath);
  perform pg_temp.p('रागिनी', loknath);
  perform pg_temp.p('पुतुल', loknath);
  x := pg_temp.p('किशोर', loknath);
  perform pg_temp.p('सोनी', x); perform pg_temp.p('मोनी', x); perform pg_temp.p('धन्नो', x); perform pg_temp.p('कुंदन', x);
  x := pg_temp.p('अशोक', loknath);
  perform pg_temp.p('अंशु', x); perform pg_temp.p('नीशु', x); perform pg_temp.p('कीशु', x);
end $$;
