// Documents by path. A transaction runs again when a document it read was
// changed before it could write, as in Firestore. `onRead` lets a test save
// something as another person right after a document is read.
function fakeDb(seed = {}) {
  const docs = new Map(Object.entries(seed));
  const versions = new Map();
  const db = { docs, scans: [], onRead: null };
  const write = (path, v, opts) => {
    docs.set(path, opts && opts.merge ? { ...docs.get(path), ...v } : v);
    versions.set(path, (versions.get(path) || 0) + 1);
  };
  const snap = (path) => {
    const data = docs.get(path);
    return { id: path.split("/").pop(), exists: data !== undefined, data: () => data };
  };
  const docRef = (path) => ({
    id: path.split("/").pop(),
    path,
    get: async () => {
      const s = snap(path);
      if (db.onRead) db.onRead(path);
      return s;
    },
    set: async (v, opts) => write(path, v, opts),
    collection: (name) => colRef(`${path}/${name}`),
  });
  const query = (path, { size = Infinity, after = "" } = {}) => ({
    limit: (n) => query(path, { size: n, after }),
    orderBy: () => query(path, { size, after }),
    startAfter: (id) => query(path, { size, after: id }),
    where: () => query(path, { size, after }),
    get: async () => {
      db.scans.push(path);
      const ids = [...docs.keys()]
        .filter((p) => p.startsWith(`${path}/`) && !p.slice(path.length + 1).includes("/"))
        .map((p) => p.slice(path.length + 1))
        .filter((id) => id > after)
        .sort()
        .slice(0, size);
      return { docs: ids.map((id) => snap(`${path}/${id}`)) };
    },
  });
  const colRef = (path) => ({ ...query(path), doc: (id = "auto") => docRef(`${path}/${id}`) });
  db.collection = colRef;
  db.getAll = async (...refs) => refs.filter((r) => r.path).map((r) => snap(r.path));
  db.runTransaction = async (run) => {
    for (let attempt = 0; attempt < 5; attempt++) {
      const read = new Map();
      const writes = [];
      const out = await run({
        get: async (ref) => {
          read.set(ref.path, versions.get(ref.path));
          return ref.get();
        },
        set: (ref, v, opts) => writes.push([ref.path, v, opts]),
      });
      if ([...read].every(([path, version]) => versions.get(path) === version)) {
        for (const w of writes) write(...w);
        return out;
      }
    }
    throw new Error("too much contention");
  };
  db.write = write;
  return db;
}

const UID = "u1";
const song = (id) => [`users/${UID}/songs/${id}`, { id, title: id, artist: "" }];

module.exports = { fakeDb, song, UID };
