-- Geçiş (2026-12-18): D1 yazımını ücrete dahil sınırın (ayda 50 milyon satır) altına indirmek için; önceki dönemde
-- 126 milyon satır yazılmıştı.
-- Canlı veritabanında 15 Kasım geçişi (migrate-2026-11-15-write-reduce.sql) hiç çalışmamıştı: sightings ve lines
-- rowid'li ve dizinliydi (görülme başına 2, lines eklemesi 4 yazım).
--
-- 1) Görülmeler dönemlik tablolara geçer (src/sightings.js). Eski sightings tablosu önceki dönemin tablosu olur:
--    içindeki görülmeler dönem bitene kadar sayılır, sonra gece işi tabloyu DROP eder (yazma ücreti yok).
--    <N> = içinde bulunulan dönem = floor(UTC gün sayısı / 15); 18 Aralık 2026 için 1387.
--    Bu deyimlerin hemen ardından yeni Worker dağıtılır (eski kod sightings tablosunu arar).
--
--   ALTER TABLE sightings RENAME TO sightings_p1386;
--   CREATE TABLE sightings_p1387 (key TEXT NOT NULL, install TEXT NOT NULL, PRIMARY KEY (key, install)) WITHOUT ROWID;
--   CREATE TABLE sightings_p1388 (key TEXT NOT NULL, install TEXT NOT NULL, PRIMARY KEY (key, install)) WITHOUT ROWID;
--
-- 2) lines WITHOUT ROWID olarak yeniden kurulur (yalnız installs>=2; tek kurulumluk eski satırların görülmesi
--    sightings_p1386'da durur, ikinci kurulum gelince satır yeniden girer). Kopya anahtarın ilk hanesine göre 16
--    parçada yapılır (tek deyim süre sınırına takılır), sonra aradaki değişiklikler alınıp tablolar yer değiştirir.

CREATE TABLE lines_new (
  key TEXT PRIMARY KEY,
  text TEXT NOT NULL,
  installs INTEGER NOT NULL DEFAULT 0,
  first_seen TEXT NOT NULL,
  last_seen TEXT NOT NULL,
  exported INTEGER NOT NULL DEFAULT 0,
  title_id TEXT,
  game TEXT
) WITHOUT ROWID;

-- 16 kez, her onaltılık hane için (0..f); son parçada üst sınır yoktur:
--   INSERT OR IGNORE INTO lines_new(key,text,installs,first_seen,last_seen,exported,title_id,game)
--     SELECT key,text,installs,first_seen,last_seen,exported,title_id,game FROM lines
--     WHERE installs>=2 AND key>='a' AND key<'b';

-- Kopya sırasında değişenler ve yer değiştirme tek işlemde (<başlangıç> = kopyanın başladığı an, ISO):
--   INSERT INTO lines_new(key,text,installs,first_seen,last_seen,exported,title_id,game)
--     SELECT key,text,installs,first_seen,last_seen,exported,title_id,game FROM lines
--     WHERE installs>=2 AND last_seen>='<başlangıç>'
--     ON CONFLICT(key) DO UPDATE SET installs=excluded.installs, last_seen=excluded.last_seen,
--       exported=MAX(lines_new.exported,excluded.exported),
--       title_id=COALESCE(lines_new.title_id,excluded.title_id), game=COALESCE(lines_new.game,excluded.game);
--   DROP TABLE lines;
--   ALTER TABLE lines_new RENAME TO lines;
--   CREATE INDEX lines_title ON lines(title_id) WHERE title_id IS NOT NULL;
