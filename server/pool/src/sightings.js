// SPDX-License-Identifier: AGPL-3.0-only
// Görülme kayıtları (hangi kurulum hangi satırı gördü) dönemlik tablolarda tutulur: sightings_p<N>, N = dönem
// numarası (UTC gün sayısı / PERIOD_DAYS). Yazma yalnız içinde bulunulan dönemin tablosuna yapılır; bir satırı
// kaç kurulumun gördüğü içinde bulunulan ve bir önceki dönemin tablolarından sayılır. Daha eski dönemin tablosu
// gece işinde DROP edilir.
//
// Neden: D1'de DELETE silinen her satır için yazma ücreti sayar, DROP TABLE saymaz ve dosyayı küçültür (canlı
// D1'de ölçüldü, 2026-12-18: 200.000 satırlık tablonun DROP'u rows_written 0, boyut 13 MB -> 12 KB). Tek kurulumun
// gördüğü ve kimsenin doğrulamadığı satırlar (çoğu OCR çöpü) böylece ücretsiz temizlenir, veritabanı sınırsız
// büyümez. Bir satırın doğrulanması için iki kurulumun onu 15–30 gün içinde görmesi yeter.
//
// Tablolar WITHOUT ROWID: görülme başına tek satır yazımı (rowid'li tabloda tablo satırı + dizin girdisi = 2).

export const PERIOD_DAYS = 15;
const DAY_MS = 86400000;

/** Tarihin dönem numarası. */
export const periodOf = (date = new Date()) => Math.floor(date.getTime() / DAY_MS / PERIOD_DAYS);

/** Dönemin görülme tablosunun adı. */
export const sightingsTable = (period) => `sightings_p${Math.trunc(period)}`;

const createSql = (period) =>
  `CREATE TABLE IF NOT EXISTS ${sightingsTable(period)} ` +
  "(key TEXT NOT NULL, install TEXT NOT NULL, PRIMARY KEY (key, install)) WITHOUT ROWID";

/** Önceki, şimdiki ve sonraki dönemin tablolarını (yoksa) kurar; daha eski iki dönemin tablosunu siler.
 *  Her gece çalışır ve yinelenebilir: var olan tabloyu kurmak ve olmayan tabloyu silmek yazma saymaz. */
export async function rotateSightings(env, now = new Date()) {
  const n = periodOf(now);
  await env.DB.batch([
    ...[n - 1, n, n + 1].map((p) => env.DB.prepare(createSql(p))),
    ...[n - 2, n - 3].map((p) => env.DB.prepare(`DROP TABLE IF EXISTS ${sightingsTable(p)}`)),
  ]);
  return { period: n };
}

/** Kurulumun görülmesi: içinde bulunulan döneme yazılır; aynı kurulum satırı önceki dönemde gördüyse yazılmaz.
 *  Bağlanan değerler: key, install, key, install. */
export const sightingSql = (period) =>
  `INSERT OR IGNORE INTO ${sightingsTable(period)}(key,install) ` +
  `SELECT ?,? WHERE NOT EXISTS (SELECT 1 FROM ${sightingsTable(period - 1)} WHERE key=? AND install=?)`;

/** Satırı görenlerin sayısı iki dönemin tablolarından okunur (az önce yazılan görülme dahil); en az ikiyse lines'a
 *  girer ya da installs sayısı kesin distinct görülme sayısına eşitlenir. Tek kurulumda SELECT boş döner, yazma olmaz.
 *  Bağlanan değerler: key, text, first_seen, last_seen, title_id, game, key, key. */
export const upsertSql = (period) =>
  "INSERT INTO lines(key,text,installs,first_seen,last_seen,title_id,game) " +
  "SELECT ?,?,n,?,?,?,? FROM (SELECT COUNT(*) AS n FROM (" +
  `SELECT install FROM ${sightingsTable(period)} WHERE key=? UNION ` +
  `SELECT install FROM ${sightingsTable(period - 1)} WHERE key=?)) WHERE n>=2 ` +
  "ON CONFLICT(key) DO UPDATE SET installs=excluded.installs, last_seen=excluded.last_seen, " +
  "title_id=COALESCE(lines.title_id,excluded.title_id), game=COALESCE(lines.game,excluded.game) " +
  "WHERE lines.installs < excluded.installs";

/** Gecelik özetin ağır sorgusu: iki dönemde görülen farklı satır ve kurulum sayısı. */
export const statsSql = (period) =>
  "SELECT COUNT(DISTINCT key) AS lines, COUNT(DISTINCT install) AS installs FROM (" +
  `SELECT key, install FROM ${sightingsTable(period)} UNION ALL ` +
  `SELECT key, install FROM ${sightingsTable(period - 1)})`;
