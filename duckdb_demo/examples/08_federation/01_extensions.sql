.print "== 1. What's installed and loaded"
SELECT extension_name, installed, loaded, install_mode
FROM duckdb_extensions()
WHERE installed
ORDER BY loaded DESC, extension_name;

.print "== 2. Extensions load on first use"
SELECT count(*) AS loaded_before FROM duckdb_extensions() WHERE loaded;
ATTACH 'data/out/08/empty.sqlite' AS lite (TYPE sqlite);
SELECT extension_name FROM duckdb_extensions() WHERE loaded AND extension_name LIKE 'sqlite%';

.print "== 3. Lock them down"
SET autoinstall_known_extensions = false;
SET allow_community_extensions = false;
SELECT name, value FROM duckdb_settings()
WHERE name IN ('autoinstall_known_extensions', 'autoload_known_extensions', 'allow_community_extensions', 'allow_unsigned_extensions')
ORDER BY name;
