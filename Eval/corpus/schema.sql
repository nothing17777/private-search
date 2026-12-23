CREATE TABLE students (id INTEGER PRIMARY KEY, name TEXT NOT NULL);
CREATE TABLE enrollments (student_id INTEGER REFERENCES students(id), course TEXT, grade TEXT);
CREATE INDEX enrollments_by_course ON enrollments(course);
