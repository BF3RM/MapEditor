#!/usr/bin/env python3
"""Offline test (no game): a mod.db with several saves of one project keeps all of them, each with a name of its own.

Runs the statement of DataBaseManager:CreateOrUpdateDatabase in sqlite. Run from the root of the repo.
"""
import re
import sqlite3

source = open('ext/Server/DataBaseManager.lua', encoding='utf-8').read()
found = re.search(r'SQL:Query\(\[\[(UPDATE project_header SET project_name.*?)\]\]', source, re.S)
assert found, 'the headers of one name are not told apart, and the next save deletes all but the newest'

db = sqlite3.connect(':memory:')
db.execute('CREATE TABLE project_header (id INTEGER PRIMARY KEY AUTOINCREMENT, project_name TEXT)')
db.execute('CREATE INDEX idx_project_history ON project_header(project_name, id)')
db.executemany('INSERT INTO project_header (project_name) VALUES (?)', [('Kiasar',), ('Kiasar',), ('Metro',), ('Kiasar',)])

for _ in range(2):  # a second start changes nothing
    db.execute(found.group(1))
    assert db.execute('SELECT id, project_name FROM project_header ORDER BY id').fetchall() == [
        (1, 'Kiasar (save 1)'), (2, 'Kiasar (save 2)'), (3, 'Metro'), (4, 'Kiasar')]

db.execute('CREATE UNIQUE INDEX idx_project_name ON project_header(project_name)')
print('mod.db names: all checks passed')
