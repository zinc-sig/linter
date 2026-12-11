-- Statements SQL Server 2022 rejects with a syntax error with
-- QUOTED_IDENTIFIER on, as sqlcmd -I sends them. sqlcmd cuts each case into
-- batches at its GO lines, and the server parses each batch under
-- SET PARSEONLY ON; sqlcmd itself refuses the GO line of go-count-junk.
-- Each case sits under a "-- case:" line.
-- case: typo-select
selec id from student;
-- case: typo-select-later
select 1;
selec id from student;
-- case: typo-from
select id form student;
-- case: typo-where
select id from student wher id = 1;
-- case: typo-create
create tabel t (a int);
-- case: missing-from-table
select * from where id = 1;
-- case: trailing-comma
select id, name, from student;
-- case: missing-comma
select id name grade from student;
-- case: unbalanced-paren
select count(* from student;
-- case: extra-paren
select (id)) from student;
-- case: group-before-where
select course_id, count(*) from enrollment group by course_id where grade > 1;
-- case: having-before-group
select course_id from enrollment having count(*) > 1 group by course_id;
-- case: order-twice
select * from student order by id order by name;
-- case: join-no-table
select * from student join on student.id = 1;
-- case: join-no-on
select * from student s join enrollment e;
-- case: unclosed-string
select 'abc from student;
-- case: unclosed-bracket
select [name from student;
-- case: unclosed-comment
select 1 /* never closed
from student;
-- case: insert-no-values
insert into student (id, name) (1, 'x');
-- case: insert-set
insert into student set id = 1, name = 'x';
-- case: update-no-set
update student name = 'x' where id = 1;
-- case: update-top-no-parens
update top 2 enrollment set grade = 1;
-- case: delete-star
delete * from student;
-- case: create-table-no-type
create table bad2 (a, b int);
-- case: create-table-as-select
create table bad3 as select * from student;
-- case: create-table-if-not-exists
create table if not exists bad4 (a int);
-- case: auto-increment
create table bad5 (id int auto_increment primary key);
-- case: unsigned
create table bad6 (a int unsigned);
-- case: alter-junk
alter table student add;
-- case: alter-modify
alter table student modify name nvarchar(50);
-- case: alter-rename-column
alter table student rename column name to full_name;
-- case: drop-cascade
drop table student cascade;
-- case: index-using
create index ix_bad on student using btree (name);
-- case: case-no-end
select case when id = 1 then 'a' from student;
-- case: case-statement
declare @g int = 1;
case when @g > 0 then print 'positive' end;
-- case: in-empty
select * from student where id in ();
-- case: double-where
select * from student where id = 1 where name = 'a';
-- case: keyword-as-column
select from from student;
-- case: between
select * from enrollment where grade between 1;
-- case: window-syntax
select rank() over partition by course_id from enrollment;
-- case: cte-missing-as
with t (select 1) select * from t;
-- case: cte-without-semicolon
select 1
with t as (select 2 as x) select x from t;
-- case: union-dangling
select 1 union;
-- case: except-all
select id from student except all select student_id from enrollment;
-- case: limit
select * from student order by id limit 3;
-- case: limit-without-order
select * from student limit 3;
-- case: limit-comma
select * from student order by id limit 1, 2;
-- case: fetch-without-offset
select * from student order by id fetch first 2 rows only;
-- case: offset-without-order
select * from student offset 2 rows;
-- case: top-variable-no-parens
declare @n int = 2;
select top @n * from student;
-- case: nulls-last
select * from enrollment order by grade desc nulls last;
-- case: boolean-select
select id > 2 from student;
-- case: boolean-where
select * from student where true;
-- case: non-boolean-where
select * from student where id;
-- case: row-constructor-in
select * from enrollment where (student_id, course_id) in ((1, 1), (2, 3));
-- case: interval
select getdate() + interval '1' day;
-- case: double-pipe-concat
select name || 'x' from student;
-- case: pg-returning
insert into student values (20, 'Zed') returning id;
-- case: ilike
select * from student where name ilike 'a%';
-- case: distinct-on
select distinct on (course_id) * from enrollment;
-- case: natural-join
select * from student natural join enrollment;
-- case: join-using
select * from student s join enrollment e using (id);
-- case: backticks
select `name` from `student`;
-- case: insert-on-duplicate
insert into student (id, name) values (1, 'Ann') on duplicate key update name = values(name);
-- case: replace-into
replace into student (id, name) values (1, 'Rep');
-- case: select-for-update
select * from student where id = 1 for update;
-- case: top-ties-without-order
select top 2 with ties * from student;
-- case: merge-without-semicolon
merge into enrollment as t
using (select 1 as student_id, 1 as course_id, 90 as grade) as s
on t.student_id = s.student_id and t.course_id = s.course_id
when matched then update set grade = s.grade
-- case: throw-without-semicolon
begin try
    select 1 / 0;
end try
begin catch
    print 'failed'
    throw
end catch;
-- case: declare-without-at
declare n int;
-- case: declare-without-type
declare @x int = 1, @y;
-- case: set-without-at
set x = 1;
-- case: begin-without-end
begin
    select 1;
-- case: try-without-catch
begin try
    select 1;
end try
-- case: else-without-if
else print 'x';
-- case: begin-semicolon
begin;
-- case: start-transaction
start transaction;
-- case: end-transaction
begin transaction;
end transaction;
-- case: exists-without-parens
select * from student where exists select 1;
-- case: exec-parenthesised-arguments
exec dbo.add_grade(1, 2, 90);
-- case: create-view-not-first
select 1;
create view v_not_first as select 1 as x;
-- case: create-procedure-not-first
print 'start'
create procedure p_not_first as select 1;
-- case: create-function-not-first
declare @x int = 1;
create function dbo.f_not_first () returns int as begin return 1; end;
-- case: create-trigger-not-first
set nocount on;
create trigger trg_not_first on enrollment after insert as select 1;
-- case: create-schema-not-first
select 1;
create schema s_not_first;
-- case: function-scalar-without-begin
create function dbo.f_no_begin (@a int) returns int as return @a;
-- case: trigger-before
create trigger trg_before before insert on enrollment as select 1;
-- case: trigger-for-each-row
create trigger trg_row after insert on enrollment for each row as select 1;
-- case: procedure-language-clause
create procedure p_lang () language sql as select 1;
-- case: go-splits-statement
select
GO
1 as x;
-- case: go-splits-view
create view v_split as
GO
select 1 as x;
-- case: quoted-identifier-back-on-string
SET QUOTED_IDENTIFIER OFF
GO
SET QUOTED_IDENTIFIER ON
GO
RAISERROR("Grade out of range", 16, 1);
-- case: quoted-identifier-off-create-table
SET QUOTED_IDENTIFIER OFF
GO
create table "quoted table" ("quoted column" int);
-- case: money-point-after-newline
select $
.5 as a;
-- case: money-exponent
select $.5e2 as c;
-- case: go-count-junk
select 1 as x
GO twice
-- case: quoted-default
create table qi_default (a varchar(10) default "x");
-- case: set-parseonly-misspelt
set parsonly on;
-- case: nested-parens-union
(select top 1 id from student order by id) union (select id from course) order by 1;
-- case: go-semicolon
select 1 as x
GO;
