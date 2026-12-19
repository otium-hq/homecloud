// Print the owner's existing Audiobookshelf API token, read inside the app container.
const sqlite3 = require("sqlite3");
const username = process.argv[2];
const db = new sqlite3.Database("/config/absdatabase.sqlite", sqlite3.OPEN_READONLY);
db.get("SELECT token FROM users WHERE username = ?", [username], (err, row) => {
  if (err) { console.error(err.message); process.exit(1); }
  if (!row || !row.token) { console.error("ABS owner token not found"); process.exit(1); }
  process.stdout.write(row.token);
  db.close();
});
