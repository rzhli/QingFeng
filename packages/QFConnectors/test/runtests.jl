using Test
using QFCore
using QFData
using QFConnectors
using QFPlatforms
import Tables
import DBInterface
import HDF5
import Parquet2
import ODBC
import Postgres

include("excel_import.jl")

@testset "QFConnectors" begin
    dt = sample_table()
    dir = mktempdir()

    @testset "text export: round trip" begin
        p = joinpath(dir, "sample_out.csv")
        write_csv(dt, p)
        rt = read_table(p)
        @test table_preview(rt).columns == table_preview(dt).columns
        @test table_preview(rt).rows == table_preview(dt).rows
    end

    @testset "text export: quoting and missing" begin
        src = joinpath(dir, "tricky.csv")
        open(src, "w") do io
            print(io, "a,b\n")
            print(io, "1,\"say \"\"hi\"\", ok\"\n")
            print(io, ",\n")
        end
        t1 = read_table(src)
        out = joinpath(dir, "tricky_out.csv")
        write_csv(t1, out)
        t2 = read_table(out)
        @test table_preview(t2).rows == table_preview(t1).rows
    end

    @testset "text export: delimiter and no headers" begin
        p = joinpath(dir, "tabbed.tsv")
        write_csv(dt, p; end_of_field = "\t")
        rt = read_table(p)
        @test table_preview(rt).columns == table_preview(dt).columns
        p2 = joinpath(dir, "no_headers.csv")
        write_csv(dt, p2; headers = false)
        rt2 = read_table(p2, TextImportOptions(labels = false,
                                               column_names = ["c1", "c2", "c3"]))
        @test n_rows(rt2) == n_rows(dt)
    end

    @testset "text export: column names with delimiters, quotes and newlines" begin
        names_ = ["温度,入口", "say \"hello\"", "line\nbreak", "tab\tname", " leading space "]
        source = DataTable("Header quoting"; columns = [
            Column(name, [Float64(i), Float64(i + 10)]) for (i, name) in enumerate(names_)
        ])
        for (extension, separator) in [("csv", ","), ("tsv", "\t")]
            path = joinpath(dir, "quoted_headers." * extension)
            write_csv(source, path; end_of_field = separator)
            restored = read_table(path, TextImportOptions(normalize_names = false))
            @test column_names(restored) == names_
            @test n_cols(restored) == length(names_)
            @test n_rows(restored) == 2
            @test all(isequal(column(restored, name).data, column(source, name).data)
                      for name in names_)
        end
    end

    @testset "excel: round trip and sheet names" begin
        p = joinpath(dir, "out.xlsx")
        write_excel(dt, p)
        rt = read_excel(p)
        @test column_names(rt) == column_names(dt)
        @test all(isequal(column(rt, Symbol(n)).data, column(dt, Symbol(n)).data)
                  for n in column_names(dt))

        p2 = joinpath(dir, "multi.xlsx")
        write_excel(p2, [dt, dt])
        @test n_rows(read_excel(p2; sheet = 2)) == n_rows(dt)

        p3 = joinpath(dir, "long.xlsx")
        write_excel(dt, p3; sheet_name = "A very long worksheet name beyond limits")
        @test n_rows(read_excel(p3)) == n_rows(dt)
    end

    @testset "sqlite" begin
        p = joinpath(dir, "t.sqlite")
        write_sqlite(dt, p; table = "t1")
        @test list_sqlite_tables(p) == ["t1"]
        rt = read_sqlite(p; table = "t1")
        @test column_names(rt) == column_names(dt)
        @test all(isequal(column(rt, Symbol(n)).data, column(dt, Symbol(n)).data)
                  for n in column_names(dt))
        @test n_rows(read_sqlite(p)) == n_rows(dt)
        t2 = DataTable("t2"; columns = [Column("a", [1, missing, 3]),
                                        Column("b", ["x", missing, "z"])])
        write_sqlite(t2, p)
        rt2 = read_sqlite(p; table = "t2")
        @test isequal(collect(column(rt2, :a).data), [1, missing, 3])
        @test isequal(collect(column(rt2, :b).data), ["x", missing, "z"])
        write_sqlite(t2, p; replace = true)
        @test list_sqlite_tables(p) == ["t1", "t2"]
    end

    @testset "hdf5" begin
        p = joinpath(dir, "d.h5")
        HDF5.h5open(p, "w") do f
            f["mat"] = [1.0 2.0 3.0; 4.0 5.0 6.0]
            f["vec"] = [10.0, 20.0, 30.0]
        end
        @test sort(hdf5_datasets(p)) == ["mat", "vec"]
        m = read_hdf5(p; dataset = "mat")
        @test n_rows(m) == 2 && n_cols(m) == 3
        @test isequal(collect(column(m, Symbol("Column 2")).data), [2.0, 5.0])
        v = read_hdf5(p; dataset = "vec")
        @test n_cols(v) == 1
        @test isequal(collect(column(v, Symbol("Column 1")).data), [10.0, 20.0, 30.0])
        @test n_cols(read_hdf5(p)) == 3
        missing_ok = try
            read_hdf5(p; dataset = "nope")
            false
        catch
            true
        end
        @test missing_ok
    end

    @testset "parquet (export only)" begin
        p = joinpath(dir, "out.parquet")
        save_parquet(dt, p)
        ct = Tables.columntable(Parquet2.readfile(p))
        for n in column_names(dt)
            @test isequal(collect(ct[Symbol(n)]), collect(column(dt, Symbol(n)).data))
        end
        t2 = DataTable("t2"; columns = [Column("a", [1, missing, 3]),
                                        Column("b", ["x", missing, "z"])])
        p2 = joinpath(dir, "t2.parquet")
        save_parquet(t2, p2)
        ct2 = Tables.columntable(Parquet2.readfile(p2))
        @test isequal(collect(ct2.a), [1, missing, 3])
        @test isequal(collect(ct2.b), ["x", missing, "z"])
    end

    @testset "database: PostgreSQL read timeout options" begin
        params = QFConnectors._postgres_params
        @test params("host=localhost").read_timeout === nothing
        dsn = "host=localhost;read_timeout=30;connect_timeout=5;statement_timeout=20000"
        @test params(dsn).read_timeout == 30
        @test params(dsn; read_timeout = 0).read_timeout == 0
        overridden = params(dsn; read_timeout = 45, password = "a;b'c")
        @test overridden.read_timeout == 45
        @test overridden.connect_timeout == 5
        @test overridden.statement_timeout == 20000
        @test overridden.password == "a;b'c"
        withenv("PGDATABASE" => nothing) do
            named = params("host=localhost"; user = "a'b", read_timeout = 10)
            @test named.dbname == named.user == "a'b"
        end
        uri = "postgresql://reader@localhost/demo?read_timeout=25&sslmode=require"
        @test params(uri).read_timeout == 25
        override = params(uri; user = "writer", read_timeout = 7)
        @test override.user == "writer" && override.dbname == "demo"
        @test override.read_timeout == 7 && override.sslmode == "require"
        for invalid in (-1, true, 1.5, "10", Int64(typemax(Int32)) + 1)
            @test_throws ArgumentError db_connect(:postgres, dsn; read_timeout = invalid)
        end
        @test_throws ArgumentError db_connect(:odbc, "DSN=unused"; read_timeout = 5)
    end

    @testset "database: postgres (guarded)" begin
        dsn = get(ENV, "QF_TEST_POSTGRES_DSN",
                  "host=127.0.0.1;port=5432;user=postgres;password=postgres;dbname=postgres;connect_timeout=3")
        conn = try
            db_connect(:postgres, dsn; read_timeout = 15)
        catch e
            haskey(ENV, "QF_TEST_POSTGRES_DSN") && rethrow()
            @info "postgres not reachable, skipping database tests" ex = first(sprint(showerror, e), 120)
            nothing
        end
        conn === nothing && return
        try
            db_write_table(conn, dt, "qf_p7_test"; replace = true)
            @test "qf_p7_test" in db_tables(conn)
            rt = db_readtable(conn, "SELECT * FROM \"qf_p7_test\" ORDER BY 1"; name = "pg")
            @test column_names(rt) == column_names(dt)
            for n in column_names(dt)
                @test isequal(collect(column(rt, Symbol(n)).data),
                              collect(column(dt, Symbol(n)).data))
            end
        finally
            ok = try
                DBInterface.execute(conn, "DROP TABLE IF EXISTS \"qf_p7_test\"")
                true
            catch
                false
            end
            db_close(conn)
        end

        timed = db_connect(:postgres, dsn; read_timeout = 1)
        try
            err = try
                db_readtable(timed, "SELECT 1 AS value FROM pg_sleep(3)")
                nothing
            catch ex
                ex
            end
            @test err isa Postgres.Error && err.code == "08006"
            @test !isopen(timed)
        finally
            db_close(timed)
        end
    end

    @testset "database: odbc (guarded)" begin
        drivers = try
            ODBC.drivers()
        catch
            Dict{String, String}()
        end
        dsns = try
            ODBC.dsns()
        catch
            Dict{String, String}()
        end
        if isempty(drivers) && isempty(dsns)
            @info "no ODBC drivers or DSNs configured; odbc path is compile-checked only"
        end
        failed_as_expected = try
            db_connect(:odbc, "DSN=qf_missing_dsn")
            false
        catch
            true
        end
        @test failed_as_expected
    end

    @testset "automation: object model" begin
        app = Application()
        @test n_documents(app) == 0
        @test current_document(app) === nothing
        @test_throws ArgumentError get_data_table(app)

        csv = joinpath(dir, "automation_sample.csv")
        write_csv(dt, csv)
        doc = open_document(app, csv)
        @test n_documents(app) == 1
        @test current_document(app) === doc
        @test get_data_table(doc) === doc.table
        @test get_data_table(app) === doc.table
        @test column_names(doc) == ["Temperature", "Yield", "Replicate"]
        @test n_rows(doc) == 8
        @test n_cols(doc) == 3
        @test get_cell(doc, "Yield", 1) == 41.2
        @test column(doc, :Yield).data[1] == 41.2
        set_cell!(doc, "Yield", 1, 17.5)
        @test get_cell(doc, "Yield", 1) == 17.5
        set_cell!(doc, "Yield", 1, 41.2)
        @test_throws ArgumentError get_cell(doc, "Nope", 1)

        @test run_jsl(app, "x = 40 + 2;") == 42
        @test run_jsl(app, "x + 1;") == 43

        rep = launch_platform(app, :Distribution; roles = RoleSpec(y = [:Yield]))
        @test rep isa AnalysisReport
        @test rep.platform == :Distribution
        @test occursin("Distribution", render_text(rep))
        @test occursin("Mean", render_text(rep))
        @test occursin("Distribution(", join(script_log(app.session), "\n"))

        rep2 = run_jsl(app, join(rep.script, "\n"))
        @test rep2 isa AnalysisReport

        add_column!(doc, "RowNo", collect(1:8))
        @test n_cols(doc) == 4
        @test has_column(doc.table, "RowNo")

        out = joinpath(dir, "auto.qf")
        save_as(doc, out)
        rt = QFData.load_table(out)
        @test column_names(rt) == column_names(doc.table)
        for n in column_names(doc.table)
            @test isequal(collect(column(rt, Symbol(n)).data),
                          collect(column(doc, Symbol(n)).data))
        end

        csv_out = joinpath(dir, "auto_out.csv")
        save_as(doc, csv_out)
        rt2 = read_table(csv_out)
        @test table_preview(rt2).rows == table_preview(doc.table).rows

        doc2 = open_document(app, csv_out)
        @test n_documents(app) == 2
        @test current_document(app) === doc2
        set_current_document!(app, doc)
        @test current_document(app) === doc
        close_document!(app, doc2)
        @test n_documents(app) == 1
        close_document!(app, doc)
        @test current_document(app) === nothing
        @test app.session.table === nothing

        xp = joinpath(dir, "auto.xlsx")
        write_excel(dt, xp)
        docx = open_document(app, xp)
        @test n_rows(docx) == n_rows(dt)
        @test column_names(docx) == column_names(dt)
        close_document!(app, docx)

        txt = export_script(app)
        @test startswith(txt, "// QingFeng script")
        @test occursin("Open(", txt)

        quit!(app)
        @test app.visible == false
        @test n_documents(app) == 0
        @test app.session.table === nothing
    end
end
