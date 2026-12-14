## Basic tests for simple utilities within BB
using BinaryBuilder, Test, Pkg, UUIDs
using BinaryBuilder: preferred_runner, resolve_jlls, CompilerShard, preferred_libgfortran_version, preferred_cxxstring_abi, gcc_version, available_gcc_builds, getversion, generate_compiler_wrappers!, getpkg, build_project_dict
using BinaryBuilder: BUILD_META_VERSION, build_meta_path, read_build_meta, tarball_lookup_table, tarball_platform_key, write_build_meta, requested_platforms
using BinaryBuilder.BinaryBuilderBase
using BinaryBuilder.Wizard

@testset "File Collection" begin
    temp_prefix() do prefix
        # Create a file and a link, ensure that only the one file is returned by collect_files()
        f = joinpath(prefix, "foo")
        f_link = joinpath(prefix, "foo_link")
        touch(f)
        symlink(f, f_link)
        d = joinpath(prefix, "bar")
        d_link = joinpath(prefix, "bar_link")
        mkpath(d)
        symlink(d, d_link)

        files = collect_files(prefix)
        @test length(files) == 3
        @test realpath(f) in files
        @test realpath(f_link) in files
        @test !(realpath(d) in files)
        @test !(realpath(d_link) in files)
        @test d_link in files

        collapsed_files = collapse_symlinks(files)
        @test length(collapsed_files) == 1
        @test realpath(f) in collapsed_files

        files = collect_files(prefix, exclude_dirs = false)
        @test length(files) == 4
        @test realpath(f) in files
        @test realpath(f_link) in files
        @test realpath(d) in files
        @test realpath(d_link) in files

        files = collect_files(prefix, islink)
        @test length(files) == 2
        @test !(realpath(f) in files)
        @test f_link in files
        @test !(realpath(d) in files)
        @test d_link in files

        files = collect_files(prefix, islink, exclude_dirs = false)
        @test length(files) == 2
        @test !(realpath(f) in files)
        @test f_link in files
        @test !(realpath(d) in files)
        @test d_link in files
    end
end

@testset "environment and history saving" begin
    mktempdir() do temp_path
        # This is a litmus test, to catch any errors before we do a `@test_throws`
        @test_logs (:error, r"^Unable to find valid license file") match_mode=:any autobuild(
            temp_path,
            "this_will_pass",
            v"1.0.0",
            # No sources to speak of
            FileSource[],
            # Just exit with code 0
            """
            exit 0
            """,
            # Build for this platform
            [platform],
            # No products
            Product[],
            # No dependencies
            Dependency[],
        )

        @test_throws ErrorException autobuild(
            temp_path,
            "this_will_fail",
            v"1.0.0",
            FileSource[],
            # Simple script that just sets an environment variable
            """
            MARKER=1
            exit 1
            """,
            [platform],
            Product[],
            Dependency[],
        )

        # build_path is the nonce'd build directory
        build_path = joinpath(temp_path, "build", triplet(platform))
        build_path = joinpath(build_path, first(readdir(build_path)))

        # Ensure that we get a metadir, and that our history and .env files are in there!
        metadir = joinpath(build_path, "metadir")
        @test isdir(metadir)

        hist_file = joinpath(metadir, ".bash_history")
        env_file = joinpath(metadir, ".env")
        @test isfile(hist_file)
        @test isfile(env_file)

        # Test that exit 1 is in .bash_history
        @test occursin("\nexit 1\n", read(open(hist_file), String))

        # Test that MARKER=1 is in .env:
        @test occursin("\nMARKER=1\n", read(open(env_file), String))

        # Delete the build path
        rm(build_path, recursive = true)
    end
end

@testset "Debug Prompt (Flag Generated Logs)" begin
    mktempdir() do build_path
        log_dir = joinpath(build_path, "srcdir")
        mkdir(log_dir)
        @test "Build failed, launching debug shell:" == BinaryBuilder.compose_debug_prompt(build_path)

        logfile_path = joinpath(log_dir, "errors.log")
        write(logfile_path, "sample log message")
        @test "Build failed, the following log files were generated:\n  - $(replace(logfile_path, "$build_path" => "\${WORKSPACE}"))\n\nLaunching debug shell:\n" == BinaryBuilder.compose_debug_prompt(build_path)
    end
end

@testset "Wizard Utilities" begin
    # Make sure canonicalization does what we expect
    zmq_url = "https://github.com/zeromq/zeromq3-x/releases/download/v3.2.5/zeromq-3.2.5.tar.gz"
    @test Wizard.canonicalize_source_url(zmq_url) == zmq_url
    this_url = "https://github.com/JuliaPackaging/BinaryBuilder.jl/blob/1fee900486baedfce66ddb24872133ef36b9d899/test/wizard.jl"
    this_url_ans = "https://raw.githubusercontent.com/JuliaPackaging/BinaryBuilder.jl/1fee900486baedfce66ddb24872133ef36b9d899/test/wizard.jl"
    @test Wizard.canonicalize_file_url(this_url) == this_url_ans

    # Make sure normalization does what we expect
    @test Wizard.normalize_name("foo/libfoo.tar.gz") == "libfoo"
    @test Wizard.normalize_name("foo/libfoo-2.dll") == "libfoo"
    @test Wizard.normalize_name("libfoo") == "libfoo"

    # with_gitcreds
    local creds_outer = nothing
    Wizard.with_gitcreds("user", "password") do creds
        @test creds isa LibGit2.UserPasswordCredential
        @test hasproperty(creds, :user)
        @test hasproperty(creds, :pass)
        creds_outer = creds # assign to parent scope, so that we can check on it later
        @test creds.user == "user"
        @test String(read(creds.pass)) == "password"
        @test !Base.isshredded(creds.pass)
    end
    @test creds_outer isa LibGit2.UserPasswordCredential
    @test creds_outer.user == ""
    @test Base.isshredded(creds_outer.pass)
    @test eof(creds_outer.pass)
    # in case it throws:
    creds_outer = nothing
    @test_throws ErrorException Wizard.with_gitcreds("user", "password") do creds
        creds_outer = creds
        error("...")
    end
    @test creds_outer isa LibGit2.UserPasswordCredential
    @test creds_outer.user == ""
    @test Base.isshredded(creds_outer.pass)
    @test eof(creds_outer.pass)
end

@testset "State serialization" begin
    state = Wizard.WizardState()
    state.step = :step34
    state.platforms = [Platform("x86_64", "linux")]
    state.source_urls = ["http://127.0.0.1:14444/a/source.tar.gz"]
    state.source_files = [BinaryBuilder.SetupSource{ArchiveSource}("/tmp/source.tar.gz", bytes2hex(sha256("a")), "")]
    state.name = "libfoo"
    state.version = v"1.0.0"
    state.dependencies = [Dependency(PackageSpec(;name="Zlib_jll")),
                          Dependency(PackageSpec(;name="CompilerSupportLibraries_jll"))]
    state.history = "exit 1"

    io = Dict()
    Wizard.serialize(io, state)
    new_state = Wizard.unserialize(io)

    for field in fieldnames(Wizard.WizardState)
        @test getfield(state, field) == getfield(new_state, field)
    end
end

# Test that updating Yggdrasil works
@testset "Yggdrasil" begin
    Core.eval(Wizard, :(yggdrasil_updated = false))
    @test_logs (:info, r"Yggdrasil") Wizard.get_yggdrasil()
end

@testset "Registration utils" begin
    name = "CGAL"
    version = v"1"
    dependencies = [Dependency("boost_jll"), Dependency("GMP_jll"),
                    Dependency("MPFR_jll"), Dependency("Zlib_jll")]
    dict = build_project_dict(name, version, dependencies)
    @test dict["name"] == "$(name)_jll"
    @test dict["version"] == "1.0.0"
    @test dict["uuid"] == "8fcd9439-76b0-55f4-a525-bad0597c05d8"
    @test dict["compat"] == Dict{String,Any}("julia" => "1.0", "JLLWrappers" => "1.7.0", "Pkg" => "< 0.0.1, 1", "Libdl" => "< 0.0.1, 1", "Artifacts" => "< 0.0.1, 1")
    @test all(in.(
        (
            "Pkg"       => "44cfe95a-1eb2-52ea-b672-e2afdf69b78f",
            "Libdl"     => "8f399da3-3557-5675-b5ff-fb832c97cbdb",
            "GMP_jll"   => "781609d7-10c4-51f6-84f2-b8444358ff6d",
            "MPFR_jll"  => "3a97d323-0669-5f0c-9066-3539efd106a3",
            "Zlib_jll"  => "83775a58-1f1d-513f-b197-d71354ab007a",
            "boost_jll" => "28df3c45-c428-5900-9ff8-a3135698ca75",
        ), Ref(dict["deps"])))
    project = Pkg.Types.Project(dict)
    @test project.name == "$(name)_jll"
    @test project.uuid == UUID("8fcd9439-76b0-55f4-a525-bad0597c05d8")
    # Make sure that a `BuildDependency` can't make it to the list of
    # dependencies of the new JLL package
    @test_throws AssertionError build_project_dict(name, version, [BuildDependency("Foo_jll")])
    # The compat of both `Dependency` and `RuntimeDependency` ends up in the project
    dict = build_project_dict(name, version, [Dependency("GMP_jll"; compat="6.2"),
                                              RuntimeDependency("Zlib_jll"; compat="1.2.13")])
    @test dict["compat"]["GMP_jll"] == "6.2"
    @test dict["compat"]["Zlib_jll"] == "1.2.13"
    @test haskey(dict["deps"], "Zlib_jll")

    version = v"1.6.8"
    next_version = BinaryBuilder.get_next_wrapper_version("Xorg_libX11", version)
    @test next_version.major == version.major
    @test next_version.minor == version.minor
    @test next_version.patch == version.patch

    # This decides whether the registration PR is titled "New package" or "New version"
    @test BinaryBuilder._package_is_registered("Xorg_libX11_jll")
    @test !BinaryBuilder._package_is_registered("DefinitelyNotARegisteredPackage_jll")

    # Ensure passing a Julia dependency bound works
    dict = build_project_dict(name, version, dependencies, "1.4")
    @test dict["compat"] == Dict{String,Any}("julia" => "1.4", "JLLWrappers" => "1.7.0", "Pkg" => "< 0.0.1, 1", "Libdl" => "< 0.0.1, 1", "Artifacts" => "< 0.0.1, 1")

    dict = build_project_dict(name, version, dependencies, "~1.4")
    @test dict["compat"] == Dict{String,Any}("julia" => "~1.4", "JLLWrappers" => "1.7.0", "Pkg" => "< 0.0.1, 1", "Libdl" => "< 0.0.1, 1", "Artifacts" => "< 0.0.1, 1")

    @test_throws ErrorException build_project_dict(name, version, dependencies, "nonsense")

    # Ensure passing a JLLWrappers dependency bound works
    dict = build_project_dict(name, version, dependencies; jllwrappers_compat="1.4.0")
    @test dict["compat"] == Dict{String,Any}("julia" => "1.0", "JLLWrappers" => "1.4.0", "Pkg" => "< 0.0.1, 1", "Libdl" => "< 0.0.1, 1", "Artifacts" => "< 0.0.1, 1")

    # Ensure passing compat bounds works
    dependencies = [
        Dependency(PackageSpec(name="libLLVM_jll"), compat="=9.0.0"),
    ]
    dict = build_project_dict("Clang", v"9.0.1+2", dependencies)
    @test dict["compat"]["julia"] == "1.0"
    @test dict["compat"]["libLLVM_jll"] == "=9.0.0"

    dependencies = [
        Dependency(PackageSpec(name="libLLVM_jll"), compat="8.3 - 10"),
    ]
    dict = build_project_dict("Clang", v"9.0.1+2", dependencies)
    @test dict["compat"]["julia"] == "1.0"
    @test dict["compat"]["libLLVM_jll"] == "8.3 - 10"

    dependencies = [
        Dependency(PackageSpec(name="libLLVM_jll"), compat="8.3"),
    ]
    dict = build_project_dict("Clang", v"9.0.1+2", dependencies)
    @test dict["compat"]["libLLVM_jll"] == "8.3"
end

@testset "Deployment checks" begin
    @test BinaryBuilder.update_registry_checked(() -> nothing) === nothing
    err = with_logger(NullLogger()) do
        try
            BinaryBuilder.update_registry_checked(() -> @error "registry update failed")
        catch err
            err
        end
    end
    @test err isa ErrorException
    @test occursin("registry update failed", err.msg)

    mktempdir() do dir
        remote_path = joinpath(dir, "remote.git")
        remote_repo = LibGit2.init(remote_path, true)
        close(remote_repo)

        repo_path = joinpath(dir, "local")
        repo = LibGit2.init(repo_path)
        signature = LibGit2.Signature("BinaryBuilder tests", "binarybuilder@example.com")
        credentials = LibGit2.CachedCredentials()

        write(joinpath(repo_path, "file"), "first")
        LibGit2.add!(repo, "file")
        first_commit = LibGit2.commit(repo, "first"; author=signature, committer=signature)
        LibGit2.push(repo; remoteurl=remote_path, refspecs=["HEAD:refs/heads/main"])
        @test BinaryBuilder.fetch_remote_main(repo, remote_path, credentials) == first_commit

        write(joinpath(repo_path, "file"), "second")
        LibGit2.add!(repo, "file")
        second_commit = LibGit2.commit(repo, "second"; author=signature, committer=signature)
        @test_throws ErrorException BinaryBuilder.verify_remote_main(
            repo, remote_path, credentials, second_commit)
        close(repo)
    end
end

@testset "Tarball lookup" begin
    # `main_tarball_platform` itself is covered in jll.jl; this is about the table
    mktempdir() do dir
        # A directory in here must not produce a warning, let alone one per platform
        mkpath(joinpath(dir, "L"))
        names = [
            "Clang_unified.v0.1.7.x86_64-linux-gnu-cxx11-llvm_version+20.tar.gz",
            "Clang_unified-logs.v0.1.7.x86_64-linux-gnu-cxx11-llvm_version+20.tar.gz",
            # Tag order here disagrees with the canonical triplet on purpose
            "Clang_unified.v0.1.7.x86_64-linux-gnu-cxx11-sanitize+memory-llvm_version+20.tar.gz",
            "Clang_unified.v0.1.7.aarch64-apple-darwin-llvm_version+20.tar.gz",
            "Clang_unified.v0.1.7.x86_64-unknown-freebsd11.1-llvm_version+20.tar.gz",
        ]
        foreach(n -> touch(joinpath(dir, n)), names)

        table = tarball_lookup_table(dir)
        @test length(table) == 4    # the logs tarball and the directory are skipped

        # Lookup by an equivalent platform finds the differently-spelled tarball
        sanitize = parse(Platform, "x86_64-linux-gnu-cxx11-llvm_version+20-sanitize+memory")
        @test table[tarball_platform_key(sanitize)] == "Clang_unified.v0.1.7.x86_64-linux-gnu-cxx11-sanitize+memory-llvm_version+20.tar.gz"

        plain = parse(Platform, "x86_64-linux-gnu-cxx11-llvm_version+20")
        @test table[tarball_platform_key(plain)] == "Clang_unified.v0.1.7.x86_64-linux-gnu-cxx11-llvm_version+20.tar.gz"

        darwin = parse(Platform, "aarch64-apple-darwin-llvm_version+20")
        @test table[tarball_platform_key(darwin)] == "Clang_unified.v0.1.7.aarch64-apple-darwin-llvm_version+20.tar.gz"

        # The FreeBSD os_version fallback in `rebuild_jll_package` looks up this key
        freebsd = parse(Platform, "x86_64-unknown-freebsd-llvm_version+20")
        @test !haskey(table, tarball_platform_key(freebsd))
        freebsd["os_version"] = "11.1"
        @test table[tarball_platform_key(freebsd)] == "Clang_unified.v0.1.7.x86_64-unknown-freebsd11.1-llvm_version+20.tar.gz"
    end
end

@testset "Build metadata sidecars" begin
    products = [LibraryProduct("libfoo", :libfoo), ExecutableProduct("fooifier", :fooifier)]
    products_info = Dict{Product,Any}(
        products[1] => Dict("path" => "lib/libfoo.so", "soname" => "libfoo.so.1"),
        products[2] => Dict("path" => "bin/fooifier"),
    )
    git_hash = Base.SHA1("88fde0dad4d44d2971f23db6b2e01e79e73b1498")

    # The sidecar must not look like a tarball: Yggdrasil collects `*.tar.*` as artifacts
    # and uploads the lot to the GitHub release.
    @test build_meta_path("/tmp/Foo.v1.0.0.x86_64-linux-gnu.tar.gz") == "/tmp/Foo.v1.0.0.x86_64-linux-gnu.meta.json"
    @test build_meta_path("/tmp/Foo.v1.0.0.x86_64-linux-gnu.tar.xz") == "/tmp/Foo.v1.0.0.x86_64-linux-gnu.meta.json"

    mktempdir() do dir
        tarball_path = joinpath(dir, "Foo.v1.0.0.x86_64-linux-gnu.tar.gz")
        write(tarball_path, "not really a tarball, but it hashes just the same\n")
        tarball_hash = open(io -> bytes2hex(sha256(io)), tarball_path)
        write_build_meta(tarball_path, tarball_hash, git_hash, products_info)
        meta_path = build_meta_path(tarball_path)
        @test isfile(meta_path)

        # Round-trip
        got = read_build_meta(tarball_path, products)
        @test got !== nothing
        @test got[1] == tarball_hash
        @test got[2] == git_hash
        @test got[3][products[1]]["path"] == "lib/libfoo.so"
        @test got[3][products[1]]["soname"] == "libfoo.so.1"
        @test got[3][products[2]]["path"] == "bin/fooifier"

        # A sidecar somewhere else entirely
        mktempdir() do other_dir
            @test read_build_meta(tarball_path, products; meta_dir=other_dir) === nothing
            cp(meta_path, joinpath(other_dir, basename(meta_path)))
            @test read_build_meta(tarball_path, products; meta_dir=other_dir) !== nothing
        end

        # Anything we can't trust must be refused, so the caller falls back to unpacking
        original = read(meta_path, String)
        restore() = write(meta_path, original)

        write(meta_path, "{ not json")
        @test (@test_logs (:warn, r"falling back") read_build_meta(tarball_path, products)) === nothing

        restore(); write(meta_path, replace(original, "\"version\":$(BUILD_META_VERSION)" => "\"version\":$(BUILD_META_VERSION + 1)"))
        @test (@test_logs (:warn, r"falling back") read_build_meta(tarball_path, products)) === nothing

        restore(); write(meta_path, replace(original, "Foo.v1.0.0" => "Bar.v1.0.0"))
        @test (@test_logs (:warn, r"falling back") read_build_meta(tarball_path, products)) === nothing

        restore(); write(meta_path, replace(original, tarball_hash => repeat("0", 64)))
        @test (@test_logs (:warn, r"falling back") read_build_meta(tarball_path, products)) === nothing

        restore(); write(meta_path, replace(original, "88fde0da" => "zzzzzzzz"))
        @test (@test_logs (:warn, r"falling back") read_build_meta(tarball_path, products)) === nothing

        restore(); write(meta_path, replace(original, "lib/libfoo.so" => "../libfoo.so"))
        @test (@test_logs (:warn, r"falling back") read_build_meta(tarball_path, products)) === nothing

        restore(); write(meta_path, replace(original, "libfoo.so.1" => "", count=1))
        @test (@test_logs (:warn, r"falling back") read_build_meta(tarball_path, products)) === nothing

        # A product the sidecar knows nothing about
        restore()
        @test (@test_logs (:warn, r"falling back") read_build_meta(tarball_path, [products..., FileProduct("share/thing", :thing)])) === nothing

        # Without verification, the sidecar alone describes a tarball we don't have
        rm(tarball_path)
        got = read_build_meta(tarball_path, products; verify=false)
        @test got !== nothing
        @test got[1] == tarball_hash
        @test got[2] == git_hash
        write(meta_path, replace(original, tarball_hash => "garbage"))
        @test (@test_logs (:warn, r"malformed tarball hash") read_build_meta(tarball_path, products; verify=false)) === nothing
    end
end

@testset "Requested platforms" begin
    strategy(a, b, a_requested, b_requested) = a == b || (a_requested ? b : a) == "1.0"
    cuda_foo = Platform("x86_64", "linux"; cuda="1.2", foo="bar")
    Base.BinaryPlatforms.set_compare_strategy!(cuda_foo, "cuda", strategy)

    # tags in another order than `triplet` writes them
    requested = requested_platforms("x86_64-linux-gnu-foo+bar-cuda+1.2,i686-linux-gnu,any",
                                    [Platform("aarch64", "linux"), cuda_foo])
    @test requested[1] == cuda_foo && requested[1] !== cuda_foo
    @test platforms_match(requested[1], Platform("x86_64", "linux"; cuda="1.0"))
    @test requested[2] == Platform("i686", "linux")
    @test requested[3] isa AnyPlatform
end
