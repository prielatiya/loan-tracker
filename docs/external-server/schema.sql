-- PostgreSQL schema matching the app's collections (loans, templates, staff, pending, activity)
CREATE TABLE staff (
  id TEXT PRIMARY KEY,              -- today: Claude user id. On a server: your own user id
  username TEXT UNIQUE,             -- new on a server
  password_hash TEXT,               -- new on a server (bcrypt/argon2), never plain text
  display_name TEXT,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','disabled')),
  perm_view BOOLEAN NOT NULL DEFAULT TRUE,
  perm_message BOOLEAN NOT NULL DEFAULT TRUE,
  perm_mark BOOLEAN NOT NULL DEFAULT TRUE,
  perm_docs BOOLEAN NOT NULL DEFAULT FALSE,
  is_admin BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE pending (id TEXT PRIMARY KEY, requested_at TIMESTAMPTZ NOT NULL DEFAULT now());
CREATE TABLE loans (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  phone TEXT,
  equipment TEXT,
  due_date DATE,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','returned')),
  returned_at TIMESTAMPTZ,
  handled_at TIMESTAMPTZ,           -- from handled.at
  handled_by TEXT REFERENCES staff(id),
  handled_due DATE,                 -- from handled.due: handled mark is void if due_date changes
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX loans_due ON loans(status, due_date);
CREATE INDEX loans_name ON loans(lower(name));
CREATE TABLE templates (
  id TEXT PRIMARY KEY, name TEXT NOT NULL,
  body TEXT NOT NULL,               -- fixed text; only {שם} is replaced by the customer name
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE activity (
  id TEXT PRIMARY KEY,
  at TIMESTAMPTZ NOT NULL,
  staff_id TEXT REFERENCES staff(id),
  type TEXT NOT NULL,               -- message, returned, handled, undo, docs, cust_add, cust_edit, cust_del, staff, import
  loan_id TEXT,
  customer TEXT,
  template TEXT,
  details JSONB
);
CREATE INDEX activity_at ON activity(at DESC);
CREATE INDEX activity_customer ON activity(lower(customer));
