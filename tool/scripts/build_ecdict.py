import csv, sqlite3, os, sys

SRC = os.path.join(os.path.dirname(__file__), '..', '..', 'dict', 'ecdict.csv')
OUT = os.path.join(os.path.dirname(__file__), '..', '..', 'assets', 'dict', 'ecdict_mini.db')
os.makedirs(os.path.dirname(OUT), exist_ok=True)
if os.path.exists(OUT):
    os.remove(OUT)
con = sqlite3.connect(OUT)
cur = con.cursor()
cur.execute('PRAGMA journal_mode=OFF')
cur.execute('PRAGMA synchronous=OFF')
cur.execute('''CREATE TABLE entries (
  word TEXT PRIMARY KEY COLLATE NOCASE,
  phonetic TEXT,
  translation TEXT,
  definition TEXT,
  pos TEXT,
  exchange TEXT,
  bnc INTEGER DEFAULT 0,
  frq INTEGER DEFAULT 0,
  tag TEXT
)''')
count = 0
with open(SRC, newline='', encoding='utf-8') as f:
    reader = csv.DictReader(f)
    batch = []
    for row in reader:
        word = (row.get('word') or '').strip()
        if not word:
            continue
        tag = (row.get('tag') or '').strip()
        def num(k):
            try: return int(float(row.get(k) or 0))
            except Exception: return 0
        bnc, frq = num('bnc'), num('frq')
        keep = bool(tag) or (0 < bnc <= 50000) or (0 < frq <= 50000)
        if not keep:
            continue
        translation = (row.get('translation') or '').strip()
        definition = (row.get('definition') or '').strip()
        if not translation and not definition:
            continue
        batch.append((word, (row.get('phonetic') or '').strip(), translation,
                      definition, (row.get('pos') or '').strip(),
                      (row.get('exchange') or '').strip(), bnc, frq, tag))
        if len(batch) >= 2000:
            cur.executemany('INSERT OR REPLACE INTO entries VALUES (?,?,?,?,?,?,?,?,?)', batch)
            count += len(batch); batch = []
    if batch:
        cur.executemany('INSERT OR REPLACE INTO entries VALUES (?,?,?,?,?,?,?,?,?)', batch)
        count += len(batch)
cur.execute('CREATE INDEX idx_entries_word ON entries(word)')
con.commit()
con.execute('VACUUM')
con.close()
print('entries:', count)
print('size MB:', round(os.path.getsize(OUT)/1024/1024, 1))
