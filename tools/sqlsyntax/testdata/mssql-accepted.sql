-- Statements SQL Server 2022 parses without a syntax error with
-- QUOTED_IDENTIFIER on, as sqlcmd -I sends them. sqlcmd cuts each case into
-- batches at its GO lines, and the server parses each batch under
-- SET PARSEONLY ON. Each case is one statement, or a few, under a
-- "-- case:" line.
-- case: select-basic
select id, name from student where id > 2 order by name desc;
-- case: select-top
select top 3 id, name from student order by name desc;
-- case: select-top-percent-ties
select top (10) percent with ties student_id, grade from enrollment order by grade desc;
-- case: select-top-variable
declare @n int = 2;
select top (@n) * from student order by id;
-- case: select-join-group-having
select c.code, count(*) as n, round(avg(cast(e.grade as decimal(5, 2))), 1) as avg_grade from enrollment e join course c on c.id = e.course_id group by c.code having count(*) >= 3;
-- case: left-outer-join
select s.name, e.grade from student s left outer join enrollment e on e.student_id = s.id;
-- case: right-full-join
select s.name, c.code from student s full outer join enrollment e on e.student_id = s.id right join course c on c.id = e.course_id;
-- case: cross-join
select s.name, c.code from student s cross join course c;
-- case: comma-join
select a.name, b.name from student a, student b where a.id < b.id;
-- case: join-nested
select * from student s join (enrollment e join course c on c.id = e.course_id) on e.student_id = s.id;
-- case: join-hint
select s.name, e.grade from student s inner loop join enrollment e on e.student_id = s.id;
-- case: cross-apply
select s.name, t.grade from student s cross apply (select top 1 grade from enrollment e where e.student_id = s.id order by grade desc) t;
-- case: outer-apply
select s.name, t.n from student s outer apply (select count(*) as n from enrollment e where e.student_id = s.id) as t;
-- case: subquery-in
select name from student where id in (select student_id from enrollment where grade > 80);
-- case: subquery-exists
select name from student s where exists (select 1 from enrollment e where e.student_id = s.id and e.grade < 60);
-- case: not-in-exists
select * from student s where id not in (1, 2) and not exists (select * from enrollment e where e.student_id = s.id);
-- case: scalar-subquery
select name, (select max(grade) from enrollment e where e.student_id = s.id) as best from student s;
-- case: derived-table
select t.code, t.n from (select c.code, count(*) n from enrollment e join course c on c.id = e.course_id group by c.code) as t where t.n > 2;
-- case: any-all
select * from enrollment where grade > all (select grade from enrollment where course_id = 2) or grade = any (select 1) or grade <> some (select 2);
-- case: cte
with best as (select student_id, avg(grade) g from enrollment group by student_id) select s.name, b.g from best b join student s on s.id = b.student_id;
-- case: cte-column-list
with per_course (course_id, n) as (select course_id, count(*) from enrollment group by course_id), busy as (select course_id from per_course where n > 2) select c.code from course c join busy b on b.course_id = c.id;
-- case: cte-recursive
with n (i) as (select 1 union all select i + 1 from n where i < 5) select i from n option (maxrecursion 10);
-- case: cte-after-semicolon
select 1;
with t as (select 2 as x) select x from t;
-- case: window-rank
select s.name, e.grade, rank() over (partition by e.course_id order by e.grade desc) r from enrollment e join student s on s.id = e.student_id;
-- case: window-functions
select student_id, grade, dense_rank() over (order by grade desc) dr, ntile(4) over (order by grade) q, percent_rank() over (order by grade) pr, cume_dist() over (order by grade) cd, lead(grade, 1, 0) over (order by grade) nxt from enrollment;
-- case: window-frame
select student_id, grade, avg(grade) over (order by grade rows between 1 preceding and 1 following) m from enrollment;
-- case: window-frame-range
select sum(grade) over (order by grade range between unbounded preceding and current row) running, first_value(grade) over (order by grade) lo, last_value(grade) over (order by grade rows between unbounded preceding and unbounded following) hi from enrollment;
-- case: window-aggregate-partition
select student_id, grade, sum(grade) over (partition by student_id) total, count(*) over () everyone from enrollment;
-- case: window-clause
select student_id, row_number() over w as rn, lag(grade, 1, 0) over w as prev from enrollment window w as (partition by course_id order by grade);
-- case: window-ignore-nulls
select student_id, first_value(grade) ignore nulls over (order by student_id) as first_known, last_value(grade) respect nulls over (order by student_id) as last_seen from enrollment;
-- case: percentile-within-group
select distinct course_id, percentile_cont(0.5) within group (order by grade) over (partition by course_id) as median from enrollment;
-- case: union-all
select id from student union all select id from course union select 99;
-- case: intersect-except
select id from student intersect select student_id from enrollment except select 3;
-- case: case-expr
select name, case when id < 3 then 'low' when id < 5 then 'mid' else 'high' end as band, case id when 1 then 'one' else 'other' end as word from student;
-- case: iif-choose
select iif(grade >= 50, 'pass', 'fail') as result, choose(course_id, 'a', 'b', 'c') as letter from enrollment;
-- case: is-null-between-like
select * from student where name is not null and id between 1 and 4 and name like '[A-C]%' and name not like '%\_%' escape '\';
-- case: distinct-count
select count(distinct course_id), sum(grade), min(grade), max(grade), stdev(grade), var(grade), count_big(*) from enrollment;
-- case: offset-fetch
select * from student order by id offset 1 rows fetch next 2 rows only;
-- case: offset-fetch-first
select * from student order by id offset 0 row fetch first 1 row only;
-- case: offset-only
select * from student order by id offset 2 rows;
-- case: alias-forms
select total = count(*), avg(grade) as [average grade], max(grade) 'best', min(grade) worst from enrollment;
-- case: order-by-alias-ordinal
select course_id, count(*) as n from enrollment group by course_id order by n desc, 1;
-- case: select-no-from
select 1 as one, 'two' as two, N'três' as three;
-- case: select-variables
declare @best int, @name nvarchar(40);
select @best = max(grade) from enrollment;
set @name = (select top 1 name from student order by id);
select @best as best, @name as name;
-- case: system-functions
select @@version, @@rowcount, @@identity, @@spid, @@error, scope_identity(), newid(), db_name(), suser_sname(), object_id('dbo.student');
-- case: string-functions
select concat(name, '-', id), concat_ws(', ', name, id), len(name), datalength(name), left(name, 2), right(name, 1), substring(name, 1, 2), charindex('a', name), patindex('%[0-9]%', name), replace(name, 'a', 'b'), replicate('x', 3), stuff(name, 1, 1, ''), upper(name), lower(name), ltrim(rtrim(name)), reverse(name), translate(name, 'ab', 'cd'), name + N'!' from student;
-- case: string-agg
select course_id, string_agg(cast(student_id as varchar(10)), ',') within group (order by student_id) as members from enrollment group by course_id;
-- case: date-functions
select getdate(), sysdatetime(), dateadd(day, 1, getdate()), datediff(year, '2000-01-01', getdate()), datepart(month, getdate()), datename(weekday, getdate()), eomonth(getdate()), datefromparts(2026, 1, 31), convert(varchar(10), getdate(), 120), format(getdate(), 'yyyy-MM-dd');
-- case: cast-convert
select cast(grade as decimal(5, 2)), convert(nvarchar(20), grade), try_cast('x' as int), try_convert(date, '2026-13-01'), parse('1 Jan 2026' as date using 'en-US'), cast('2026-01-01' as datetime2(3)) from enrollment;
-- case: isnull-coalesce
select isnull(grade, 0), coalesce(grade, -1, 0), nullif(grade, 0) from enrollment;
-- case: at-time-zone
select sysdatetimeoffset() at time zone 'UTC', getutcdate() at time zone 'UTC' at time zone 'Pacific Standard Time';
-- case: greatest-least
select greatest(1, 2, 3) as hi, least(4, 5, 6) as lo, greatest(grade, 50) from enrollment;
-- case: datetrunc-date-bucket
select datetrunc(month, sysdatetime()), date_bucket(week, 1, cast(getdate() as date));
-- case: generate-series
select value from generate_series(1, 10, 2);
-- case: string-split-ordinal
select value, ordinal from string_split('a,b,c', ',', 1);
-- case: is-distinct-from
select * from enrollment where grade is distinct from null or grade is not distinct from 50;
-- case: json-constructors
select json_object('id': 1, 'name': N'Ada'), json_array(1, 2, null absent on null);
-- case: trim-characters
select ltrim('xxabc', 'x'), rtrim('abcyy', 'y'), trim(leading 'x' from 'xxabc'), trim('x' from 'xaxx');
-- case: approx-percentile
select approx_percentile_cont(0.5) within group (order by grade) as median from enrollment;
-- case: bit-functions
select bit_count(255), left_shift(1, 3), right_shift(8, 2), get_bit(5, 0), set_bit(0, 1);
-- case: shift-operators
select 1 << 3 as eight, 8 >> 2 as two;
-- case: json-functions
select json_value(N'{"a":{"b":1}}', '$.a.b'), json_query(N'{"a":[1]}', '$.a'), isjson(N'{}'), json_modify(N'{"a":1}', '$.a', 2);
-- case: json-path-exists
select json_path_exists(N'{"a":1}', '$.a'), isjson(N'1', scalar);
-- case: openjson
select j.a, j.b from openjson(N'[{"a":1,"b":"x"}]') with (a int '$.a', b nvarchar(10) '$.b') as j;
-- case: for-json
select id, name from student for json path, root('students');
-- case: for-xml
select id, name from student for xml path('student'), root('students');
-- case: values-constructor
select v.n, v.s from (values (1, 'a'), (2, 'b')) as v (n, s);
-- case: pivot
select p.[1], p.[2], p.[3] from (select course_id, grade from enrollment) as src pivot (avg(grade) for course_id in ([1], [2], [3])) as p;
-- case: unpivot
select student_id, term, mark from (select student_id, 1 as t1, 2 as t2 from enrollment) as src unpivot (mark for term in (t1, t2)) as u;
-- case: grouping-sets
select course_id, student_id, sum(grade) from enrollment group by grouping sets ((course_id), (course_id, student_id), ());
-- case: rollup-cube
select course_id, grouping(course_id) as g, count(*) from enrollment group by rollup (course_id);
select course_id, student_id, count(*) from enrollment group by cube (course_id, student_id);
-- case: with-rollup-legacy
select course_id, count(*) from enrollment group by course_id with rollup;
-- case: bracket-identifiers
select [s].[name] as [student name] from [dbo].[student] as [s] where [s].[id] = 1;
-- case: double-quoted-identifiers
select "s"."name" as "student name" from "dbo"."student" as "s";
-- case: double-quoted-ddl
create table "quoted table" ("first col" int, "second col" nvarchar(10));
-- case: double-quoted-name-not-string
-- an unknown column at run time with QUOTED_IDENTIFIER on, but no syntax error
select * from student where name = "Ada";
-- case: literals
select N'unicode', 'it''s', 0x1F, $12.50, 1e3, .5, -7, null, {d '2026-01-01'}, {ts '2026-01-01 10:00:00'};
-- case: money-without-leading-digit
declare @price money = $.99;
select @price as price, -$.5 as a, €.5 as b, £.5 as c, $ .5 as d, $.5 + $1 as e;
-- case: money-without-leading-digit-insert
insert into enrollment (student_id, course_id, grade) values (1, 1, $.75);
-- case: collate
select name from student order by name collate Latin1_General_CS_AS;
-- case: table-hints
select * from student with (nolock) where id = 1;
select * from enrollment with (updlock, rowlock) where student_id = 1;
-- case: table-hint-legacy
select * from student (nolock);
-- case: query-hints
select * from enrollment where grade > 50 option (recompile, maxdop 1);
-- case: tablesample
select * from enrollment tablesample (50 percent);
-- case: multipart-names
select o.name from master.sys.objects as o where o.type = 'U';
select * from dbo.student;
-- case: catalog-views
select table_name, column_name from information_schema.columns where table_name = 'student';
select name from sys.tables;
-- case: limit-is-an-alias
-- limit is not a keyword: it aliases student here
select * from student limit;
-- case: go-is-an-alias
-- a GO that does not stand alone on its line reaches the server, as an alias
select 1 go
-- case: empty-statements
select 1;;
;
-- case: statements-without-semicolons
select 1
select 2 select 3
update enrollment set grade = grade where 1 = 0
-- case: nested-block-comment
/* outer /* inner */ still a comment */ select 1 as x; -- trailing
-- case: insert-values
insert into student (id, name) values (7, N'Gil'), (8, N'Hal');
-- case: insert-without-into
insert student values (9, N'Ivy');
-- case: insert-select
insert into student (id, name) select id + 100, name from student where id < 3;
-- case: insert-default-values
create table #stamp (id int identity(1, 1) primary key, at datetime2 default sysdatetime());
insert into #stamp default values;
-- case: insert-exec
create table #names (name nvarchar(40));
insert into #names exec ('select name from student');
-- case: insert-output
insert into student (id, name) output inserted.id, inserted.name values (50, N'Ola');
-- case: insert-hint
insert into enrollment with (tablock) (student_id, course_id, grade) values (4, 1, 88);
-- case: identity-insert
create table #ids (id int identity(1, 1), v int);
set identity_insert #ids on;
insert into #ids (id, v) values (10, 1);
set identity_insert #ids off;
-- case: update-simple
update enrollment set grade = grade + 5 where course_id = 2;
-- case: update-compound
update enrollment set grade += 5, course_id = course_id where course_id = 2;
-- case: update-from-join
update e set e.grade = e.grade + 5 from enrollment e join course c on c.id = e.course_id where c.code = 'COMP1002';
-- case: update-top
update top (2) enrollment set grade = grade + 1;
-- case: update-output
update enrollment set grade = grade + 1 output deleted.grade as old_grade, inserted.grade as new_grade where course_id = 1;
-- case: update-variable-assign
declare @g int;
update enrollment set @g = grade = grade + 1 where student_id = 1;
-- case: delete-simple
delete from enrollment where grade < 60;
-- case: delete-without-from
delete enrollment where grade < 10;
-- case: delete-from-join
delete e from enrollment e join student s on s.id = e.student_id where s.name = N'Ada';
-- case: delete-double-from
delete from enrollment from enrollment e join student s on s.id = e.student_id where s.id = 6;
-- case: delete-top-output
delete top (1) from enrollment output deleted.* where grade is null;
-- case: output-into
create table #gone (student_id int, grade int);
delete from enrollment output deleted.student_id, deleted.grade into #gone (student_id, grade) where grade < 50;
-- case: exec-with-result-sets
exec ('select 1 as a') with result sets ((a int not null));
-- case: select-into-identity
select identity(int, 1, 1) as rn, name into #numbered from student order by name;
-- case: xml-methods
declare @x xml = N'<a><b>1</b></a>';
select @x.value('(/a/b)[1]', 'int') as b, @x.exist('/a') as has_a, @x.query('/a/b') as q;
-- case: clr-static-method
select geography::Point(22.3, 114.2, 4326).ToString() as place;
-- case: begin-end-block
begin
    select 1 as x;
    select 2 as y;
end
-- case: return-at-batch-level
if not exists (select 1 from student) return;
select count(*) from student;
-- case: order-by-case
select name from student order by case when name like 'A%' then 0 else 1 end, name;
-- case: alter-procedure-view
create procedure dbo.p_alter_demo as select 1;
GO
alter procedure dbo.p_alter_demo as select 2;
GO
create view dbo.v_alter_demo as select 1 as x;
GO
alter view dbo.v_alter_demo as select 2 as x;
-- case: uppercase-script
SET NOCOUNT ON;
DECLARE @Course INT = 2;
SELECT S.ID, S.NAME, E.GRADE
FROM DBO.STUDENT AS S
INNER JOIN DBO.ENROLLMENT AS E ON E.STUDENT_ID = S.ID
WHERE E.COURSE_ID = @Course
ORDER BY E.GRADE DESC;
-- case: truncate
truncate table enrollment;
-- case: merge
merge into enrollment as t
using (values (1, 1, 90), (6, 2, 70)) as s (student_id, course_id, grade)
on t.student_id = s.student_id and t.course_id = s.course_id
when matched and s.grade > t.grade then update set grade = s.grade
when not matched by target then insert (student_id, course_id, grade) values (s.student_id, s.course_id, s.grade)
when not matched by source and t.grade < 10 then delete
output $action, inserted.student_id, deleted.grade;
-- case: cte-update
with low as (select student_id from enrollment where grade < 60) update enrollment set grade = 60 where student_id in (select student_id from low);
-- case: cte-delete
with low as (select student_id, course_id from enrollment where grade < 60) delete from low;
-- case: cte-insert
with extra as (select id + 200 as id, name from student) insert into student (id, name) select id, name from extra;
-- case: select-into
select id, name into #copy from student where id < 3;
-- case: create-table
create table tutor (
    id int identity(1, 1) not null primary key,
    name nvarchar(40) not null default N'x',
    course_id int null references course (id) on delete cascade,
    hired date,
    pay decimal(8, 2) check (pay >= 0),
    kind char(2) not null constraint ck_tutor_kind check (kind in ('ta', 'ra')),
    constraint uq_tutor_name unique (name)
);
-- case: create-table-types
create table typed (a bit, b tinyint, c smallint, d bigint, e numeric(10, 2), f money, g smallmoney, h float(53), i real, j date, k time(3), l datetime, m datetime2(7), n datetimeoffset, o smalldatetime, p char(10), q varchar(max), r nchar(5), s nvarchar(max), t binary(16), u varbinary(max), v uniqueidentifier default newid(), w xml, x sql_variant, y rowversion, z hierarchyid);
-- case: create-table-computed
create table computed_demo (a int, b as (a * 2) persisted, c as a + 1);
-- case: create-table-keys
create table key_demo (a int not null, b int not null, c int sparse null, constraint pk_key_demo primary key clustered (a, b desc), index ix_key_demo_c nonclustered (c)) on [primary];
-- case: create-table-trailing-comma
create table trailing_demo (a int, b int,);
-- case: create-temp-tables
create table #local (a int);
create table ##global_demo (a int);
drop table #local;
-- case: table-variable
declare @t table (id int primary key, name nvarchar(40) not null, index ix_name (name));
insert into @t select id, name from student;
select * from @t;
-- case: create-table-temporal
create table course_history_demo (
    id int not null primary key clustered,
    code varchar(10) not null,
    valid_from datetime2 generated always as row start not null,
    valid_to datetime2 generated always as row end not null,
    period for system_time (valid_from, valid_to)
) with (system_versioning = on);
-- case: temporal-query
create table price_demo (id int primary key, amount money, valid_from datetime2 generated always as row start, valid_to datetime2 generated always as row end, period for system_time (valid_from, valid_to)) with (system_versioning = on (history_table = dbo.price_demo_history));
GO
select * from price_demo for system_time as of '2026-01-01';
select * from price_demo for system_time between '2026-01-01' and '2026-12-31';
-- case: create-table-ledger
create table ledger_demo (id int primary key, amount money) with (system_versioning = on, ledger = on);
create table append_demo (id int, note nvarchar(100)) with (ledger = on (append_only = on));
-- case: create-table-xml-compression
create table xml_demo (id int primary key, doc xml) with (xml_compression = on);
-- case: alter-table-add-column
alter table student add email varchar(100) null, born date null;
-- case: alter-table-alter-column
alter table student alter column name nvarchar(60) not null;
-- case: alter-table-drop-column
alter table student drop column if exists email;
-- case: alter-table-constraints
alter table enrollment add constraint ck_grade check (grade between 0 and 100);
alter table enrollment add constraint df_grade default 0 for grade;
alter table enrollment drop constraint if exists ck_grade;
-- case: alter-table-with-check
alter table enrollment with nocheck add constraint fk_enrollment_course2 foreign key (course_id) references course (id);
alter table enrollment nocheck constraint all;
alter table enrollment with check check constraint all;
-- case: alter-table-resumable-constraint
alter table course add constraint uq_course_code unique (code) with (online = on, resumable = on, max_duration = 5 minutes);
-- case: sp-rename
exec sp_rename 'student.name', 'full_name', 'column';
-- case: drop-table-if-exists
drop table if exists tutor, nothing_here;
-- case: create-index
create unique nonclustered index ix_course_code on course (code) include (title) with (fillfactor = 90, online = off);
-- case: create-index-resumable
create index ix_enrollment_grade on enrollment (grade) with (online = on, resumable = on, max_duration = 1 minutes);
-- case: create-filtered-index
create nonclustered index ix_enrollment_failing on dbo.enrollment (student_id) where grade < 50;
-- case: create-columnstore-index
create nonclustered columnstore index ncci_enrollment on enrollment (student_id, course_id, grade);
-- case: drop-index
create index ix_drop_demo on dbo.enrollment (grade);
drop index ix_drop_demo on dbo.enrollment;
drop index if exists ix_course_code on course;
-- case: alter-index
create index ix_alter_demo on dbo.enrollment (course_id);
alter index all on enrollment rebuild with (fillfactor = 80);
alter index ix_alter_demo on dbo.enrollment disable;
-- case: create-statistics
create statistics st_enrollment_grade on enrollment (grade) with fullscan;
update statistics enrollment;
-- case: create-statistics-auto-drop
create statistics st_enrollment_course on enrollment (course_id) with auto_drop = on;
-- case: create-view
create view v_passing as select s.name, e.grade from student s join enrollment e on e.student_id = s.id where e.grade >= 50;
-- case: create-view-check-option
create view v_named (sid, sname) as select id, name from student where id > 1 with check option;
-- case: create-or-alter-view
create or alter view dbo.v_course_sizes as select course_id, count(*) as n from enrollment group by course_id;
-- case: create-indexed-view
create view dbo.v_course_totals with schemabinding as
select e.course_id, count_big(*) as n, sum(isnull(e.grade, 0)) as total
from dbo.enrollment as e
group by e.course_id;
GO
create unique clustered index ix_v_course_totals on dbo.v_course_totals (course_id);
-- case: drop-view-if-exists
drop view if exists v_passing, v_named;
-- case: create-schema
create schema lab authorization dbo;
-- case: create-schema-with-table
create schema lab2 create table lab2.items (id int primary key);
-- case: create-sequence
create sequence dbo.seq_ticket as int start with 1 increment by 1 minvalue 1 no maxvalue cache 10;
-- case: sequence-use
create sequence dbo.seq_case_use start with 100;
GO
select next value for dbo.seq_case_use;
alter sequence dbo.seq_case_use restart with 1;
drop sequence if exists dbo.seq_case_use;
-- case: create-type
create type dbo.code_t from varchar(10) not null;
create type dbo.grade_rows as table (student_id int, grade int);
-- case: create-synonym
create synonym dbo.pupil for dbo.student;
-- case: procedure-basic
create procedure dbo.add_grade @student_id int, @course_id int, @grade int = 0
as
begin
    set nocount on;
    insert into enrollment (student_id, course_id, grade) values (@student_id, @course_id, @grade);
end;
-- case: procedure-parenthesised-parameters
create proc dbo.course_roster (@course_id int) as select student_id from enrollment where course_id = @course_id;
-- case: procedure-without-begin
create procedure dbo.student_count as
select count(*) from student
select count(*) from course
-- case: procedure-output-parameter
create proc dbo.count_students @n int output as select @n = count(*) from student;
GO
declare @c int;
exec dbo.count_students @n = @c output;
select @c as students;
-- case: procedure-return-code
create procedure dbo.check_grade @g int as
begin
    if @g < 0 return 1;
    return 0;
end
GO
declare @rc int;
exec @rc = dbo.check_grade -5;
select @rc;
-- case: procedure-try-catch-transaction
create or alter procedure dbo.move_student @student_id int, @from int, @to int
as
begin
    set nocount on;
    set xact_abort on;
    begin try
        begin transaction;
        update enrollment set course_id = @to where student_id = @student_id and course_id = @from;
        if @@rowcount = 0
            throw 50001, 'no such enrollment', 1;
        commit transaction;
    end try
    begin catch
        if xact_state() <> 0 rollback transaction;
        declare @msg nvarchar(2048) = error_message();
        raiserror (@msg, 16, 1);
    end catch
end;
-- case: procedure-options
create procedure dbo.recompiled with recompile, execute as owner as select 1;
-- case: procedure-table-parameter
create type dbo.grade_batch as table (student_id int, course_id int, grade int);
GO
create procedure dbo.load_grades @rows dbo.grade_batch readonly as
insert into enrollment (student_id, course_id, grade) select student_id, course_id, grade from @rows;
-- case: drop-procedure-if-exists
drop procedure if exists dbo.add_grade;
drop proc if exists dbo.course_roster;
-- case: execute-forms
exec sp_help 'student';
execute sp_helptext 'sys.sp_help';
exec ('select 1 as dynamic');
exec sp_executesql N'select * from student where id = @id', N'@id int', @id = 1;
-- case: procedure-call-without-exec
sp_help student
-- case: show-tables-is-a-procedure-call
show tables;
-- case: explain-is-a-procedure-call
explain select * from student where id = 1;
-- case: function-scalar
create function dbo.letter_grade (@g int) returns char(1)
as
begin
    return case when @g >= 80 then 'A' when @g >= 60 then 'B' else 'C' end;
end;
-- case: function-scalar-without-as
create function dbo.plus_one (@n int) returns int begin return @n + 1; end;
-- case: function-scalar-options
create function dbo.safe_ratio (@a int, @b int) returns decimal(9, 4) with schemabinding, returns null on null input
as
begin
    declare @r decimal(9, 4);
    set @r = case when @b = 0 then null else 1.0 * @a / @b end;
    return @r;
end;
-- case: function-inline-table
create function dbo.course_students (@course_id int) returns table as return (select s.id, s.name from dbo.student s join dbo.enrollment e on e.student_id = s.id where e.course_id = @course_id);
-- case: function-multi-statement
create function dbo.top_students (@n int) returns @r table (id int, name nvarchar(40), best int)
as
begin
    insert into @r (id, name, best)
    select top (@n) s.id, s.name, max(e.grade) from student s join enrollment e on e.student_id = s.id group by s.id, s.name order by max(e.grade) desc;
    return;
end;
-- case: function-use
create function dbo.double_it (@n int) returns int as begin return @n * 2; end;
GO
create function dbo.roster (@course_id int) returns table as return select student_id from dbo.enrollment where course_id = @course_id;
GO
select dbo.double_it(21) as answer;
select r.student_id, s.name from dbo.roster(1) as r cross apply (select name from student where id = r.student_id) as s;
-- case: create-or-alter-function
create or alter function dbo.full_code (@code varchar(10)) returns varchar(20) as begin return 'HK-' + @code; end;
-- case: drop-function-if-exists
drop function if exists dbo.letter_grade, dbo.course_students;
-- case: trigger-after
create trigger trg_enrollment_cap on enrollment after insert, update
as
begin
    set nocount on;
    update e set grade = 100 from enrollment e join inserted i on i.student_id = e.student_id and i.course_id = e.course_id where i.grade > 100;
end;
-- case: trigger-for-update-column
create trigger trg_enrollment_audit on dbo.enrollment for update
as
if update(grade)
begin
    select d.student_id, d.grade as old_grade, i.grade as new_grade from deleted d join inserted i on i.student_id = d.student_id and i.course_id = d.course_id;
end
-- case: trigger-instead-of
create view dbo.v_students as select id, name from dbo.student;
GO
create trigger dbo.trg_v_students_insert on dbo.v_students instead of insert
as
begin
    insert into dbo.student (id, name) select id, upper(name) from inserted;
end;
-- case: trigger-ddl
create trigger trg_no_drop on database for drop_table as
begin
    print 'tables cannot be dropped';
    rollback;
end;
-- case: trigger-enable-disable
disable trigger all on enrollment;
enable trigger all on enrollment;
-- case: drop-trigger
drop trigger if exists trg_enrollment_cap;
-- case: create-or-alter-trigger
create or alter trigger trg_course_touch on course after delete as begin set nocount on; select count(*) from deleted; end;
-- case: if-else
if exists (select 1 from enrollment where grade < 50)
begin
    print 'some students failed';
end
else
    print 'everyone passed';
-- case: if-else-no-semicolons
declare @n int = (select count(*) from student)
if @n > 3 print 'many' else print 'few'
-- case: while-loop
declare @i int = 0;
while @i < 5
begin
    set @i += 1;
    if @i = 2 continue;
    if @i = 4 break;
    print @i;
end;
-- case: goto-label
declare @tries int = 0;
retry:
set @tries = @tries + 1;
if @tries < 3 goto retry;
-- case: waitfor
waitfor delay '00:00:00.100';
-- case: print-raiserror
print 'starting';
raiserror ('checkpoint %d reached', 10, 1, 3) with nowait;
-- case: try-catch
begin try
    select 1 / 0;
end try
begin catch
    select error_number() as num, error_message() as msg, error_line() as line, error_severity() as sev, error_state() as st;
end catch;
-- case: throw-rethrow
begin try
    throw 50002, 'custom failure', 1;
end try
begin catch
    print 'caught';
    throw;
end catch;
-- case: cursor
declare @id int, @name nvarchar(40);
declare c cursor local fast_forward for select id, name from student order by id;
open c;
fetch next from c into @id, @name;
while @@fetch_status = 0
begin
    print concat(@id, ' ', @name);
    fetch next from c into @id, @name;
end
close c;
deallocate c;
-- case: transaction-basic
begin transaction;
update enrollment set grade = grade + 1 where student_id = 1;
commit transaction;
-- case: transaction-named-savepoint
begin tran grading;
save transaction before_bonus;
update enrollment set grade = grade + 10 where course_id = 3;
rollback transaction before_bonus;
commit tran grading;
-- case: transaction-error-check
begin tran;
delete from enrollment where grade is null;
if @@error <> 0
    rollback;
else
    commit;
-- case: transaction-work
begin transaction;
commit work;
begin transaction;
rollback work;
-- case: set-options
set nocount on;
set xact_abort on;
set ansi_nulls on;
set quoted_identifier on;
set dateformat ymd;
set language us_english;
set transaction isolation level read committed;
set statistics io on;
set rowcount 0;
-- case: use-database
use master;
-- case: dbcc
dbcc useroptions;
-- case: grant-revoke-deny
grant select on dbo.student to public;
deny delete on dbo.enrollment to public;
revoke select on dbo.student from public;
-- case: create-role-user
create role graders;
create user lab_reader without login;
alter role graders add member lab_reader;
-- case: create-database
create database lab_db;
-- case: identity-functions
create table #seq (id int identity(1, 1), v int);
insert into #seq (v) values (1);
select scope_identity(), ident_current('tempdb..#seq'), @@identity;
-- case: go-separator
create table go_demo (a int);
GO
insert into go_demo values (1);
GO
-- case: go-lowercase-indented
select 1 as x
  go
select 2 as y
	Go
-- case: go-count
print 'printed three times'
GO 3
-- case: go-with-comment
select 1 as x
GO -- end of the first batch
select 2 as y
-- case: go-no-final
select 1 as x
GO
select 2 as y;
-- case: go-before-create-view
select 1 as x;
GO
create view v_after_go as select 1 as x;
GO
-- case: go-script
if object_id('dbo.p_demo', 'P') is not null drop procedure dbo.p_demo;
GO
create procedure dbo.p_demo as select 1 as one;
GO
exec dbo.p_demo;
GO
-- case: go-in-block-comment
select 1 as x
/*
GO
*/
select 2 as y
-- case: go-in-string
select 'line one
GO
line two' as s;
-- case: quoted-identifier-off-raiserror
SET QUOTED_IDENTIFIER OFF
GO
CREATE PROCEDURE dbo.check_grade @g int
AS
BEGIN
    IF @g < 0 OR @g > 100
        RAISERROR("Grade %d is out of range", 16, 1, @g)
END
GO
-- case: quoted-identifier-off-throw
SET QUOTED_IDENTIFIER OFF;
GO
BEGIN TRY
    select 1 / 0 as x;
END TRY
BEGIN CATCH
    THROW 50001, "division failed", 1;
END CATCH
GO
-- case: quoted-identifier-off-waitfor-xml
SET QUOTED_IDENTIFIER OFF
GO
WAITFOR DELAY "00:00:01";
select name from student for xml path("row");
-- case: quoted-identifier-off-long-string
SET ANSI_NULLS, QUOTED_IDENTIFIER OFF
GO
insert into student (name) values ("The grade is out of range for this course; ask the course coordinator to check the enrolment record and enter it again xxxxxxxxxxxxxxxxxxxxxxxxxxxxxx");
-- case: quoted-identifier-off-in-a-branch
IF 1 = 0 SET QUOTED_IDENTIFIER OFF;
GO
RAISERROR("not raised", 0, 1);
-- case: quoted-identifier-back-on
SET QUOTED_IDENTIFIER OFF
GO
SET QUOTED_IDENTIFIER ON
GO
create table "quoted table" ("quoted column" int);
-- case: quoted-identifier-database-default
ALTER DATABASE CURRENT SET QUOTED_IDENTIFIER OFF
GO
create table "quoted after alter" ("quoted column" int);
-- case: sqlcmd-setvar
:setvar course_code COMP1002
select * from course where code = '$(course_code)';
-- case: pg-cast
select grade::int from enrollment;
