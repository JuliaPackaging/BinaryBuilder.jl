using TOML
using JSON
using UUIDs
using GitHub
using BinaryBuilder: jll_uuid, build_project_dict, get_github_author_login, Wizard

module TestJLL end

# Test that `expr` throws an error whose message matches `pattern`.  `@test_throws`
# accepts a pattern only since Julia v1.8; `showerror` also covers errors wrapped in a
# `CompositeException`.
macro test_throws_msg(pattern, expr)
    test = Expr(:macrocall, Symbol("@test"), __source__, :(occursin(pattern, msg)))
    quote
        pattern = $(esc(pattern))
        msg = try
            $(esc(expr))
            "no exception thrown"
        catch err
            sprint(showerror, err)
        end
        $test
    end
end

@testset "JLLs - utils" begin
    @testset "jll_uuid" begin
        @test jll_uuid("Zlib_jll") == UUID("83775a58-1f1d-513f-b197-d71354ab007a")
        @test jll_uuid("FFMPEG_jll") == UUID("b22a6f82-2f65-5046-a5b2-351ab43fb4e5")
    end

    @testset "build_project_dict" begin
        project = build_project_dict("LibFoo", v"1.3.5",
            [Dependency("Zlib_jll"),
            Dependency(PackageSpec(name = "XZ_jll"), compat = "=2.4.6"),
            Dependency(PackageSpec(name = "Preferences", uuid = parse(UUID, "21216c6a-2e73-6563-6e65-726566657250"))),
            Dependency("Scratch"),])
        @test project["deps"] == Dict("JLLWrappers" => "692b3bcd-3c85-4b1f-b108-f13ce0eb3210",
                                    "Artifacts"   => "56f22d72-fd6d-98f1-02f0-08ddc0907c33",
                                    "Pkg"         => "44cfe95a-1eb2-52ea-b672-e2afdf69b78f",
                                    "Zlib_jll"    => "83775a58-1f1d-513f-b197-d71354ab007a",
                                    "Libdl"       => "8f399da3-3557-5675-b5ff-fb832c97cbdb",
                                    "XZ_jll"      => "ffd25f8a-64ca-5728-b0f7-c24cf3aae800",
                                    "Preferences" => "21216c6a-2e73-6563-6e65-726566657250",
                                    "Scratch"     => "6c6a2e73-6563-6170-7368-637461726353")
        @test project["name"] == "LibFoo_jll"
        @test project["uuid"] == "b250f842-3251-58d3-8ee4-9a24ab2bab3f"
        @test project["compat"] == Dict(
            "julia" => "1.0",
            "XZ_jll" => "=2.4.6",
            "JLLWrappers" => "1.7.0",
            "Libdl" => "< 0.0.1, 1",
            "Artifacts" => "< 0.0.1, 1",
            "Pkg" => "< 0.0.1, 1",
        )
        @test project["version"] == "1.3.5"
        # Make sure BuildDependency's don't find their way to the project
        @test_throws AssertionError build_project_dict("LibFoo", v"1.3.5", [Dependency("Zlib_jll"), BuildDependency("Xorg_util_macros_jll")])
        # `Pkg` should not be a dependency if we require Julia v1.6.
        @test !haskey(BinaryBuilder.build_project_dict("foo", v"1.2", Dependency[], "1.6")["deps"], "Pkg")
    end

    @testset "main_tarball_platform" begin
        tarball_platform = BinaryBuilder.main_tarball_platform
        # Not a tarball at all: quietly not our business.  The `.meta.json` case matters --
        # those sit right next to the tarballs, and the pattern used to backtrack
        # catastrophically on them ("match limit exceeded") rather than just not matching.
        @test tarball_platform("") === nothing
        @test tarball_platform("F/Foo/products/Foo.v1.2.3.x86_64-linux-gnu.meta.json") === nothing
        @test tarball_platform("F/Foo_Bar/products/Foo_Bar.v1.2.3.aarch64-linux-gnu-cuda+12.0-cuda_platform+jetson.meta.json") === nothing
        @test tarball_platform("L") === nothing
        # Looks like a tarball, but isn't named like one: worth complaining about
        @test (@test_logs (:warn, r"does not match expected pattern") tarball_platform("F/Foo/products/nonsense.tar.gz")) === nothing
        @test tarball_platform("F/Foo/products/Foo.v1.2.3.any.tar.gz") == AnyPlatform()
        @test tarball_platform("F/Foo/products/Foo.v1.2.3.x86_64-linux-gnu.tar.gz") == Platform("x86_64", "linux")
        @test tarball_platform("F/Foo/products/Foo-logs.v1.2.3.x86_64-linux-gnu.tar.gz") === nothing
        @test tarball_platform("F/Foo/products/Foo.v1.2.3.x86_64-linux-gnu-cxx11.tar.gz") != Platform("x86_64", "linux")
        @test tarball_platform("F/Foo/products/Foo.v1.2.3.x86_64-linux-gnu.tar.gz") != Platform("x86_64", "linux"; cxxstring_abi="cxx11")
        @test tarball_platform("F/Foo/products/Foo.v1.2.3.x86_64-linux-gnu-cxx11.tar.gz") == Platform("x86_64", "linux"; cxxstring_abi="cxx11")
        # The two spellings of the same platform have to land on the same lookup key
        cuda = Platform("aarch64", "linux"; cuda="12.0", cuda_platform="jetson")
        @test tarball_platform("F/Foo_Bar/products/Foo_Bar.v1.2.3.aarch64-linux-gnu-cuda+12.0-cuda_platform+jetson.tar.gz") == cuda
        @test tarball_platform("F/Foo_Bar/products/Foo_Bar.v1.2.3.aarch64-linux-gnu-cuda_platform+jetson-cuda+12.0.tar.gz") == cuda
        @test tarball_platform("F/Foo/Foo@1.2/products/Foo.v1.2.3.x86_64-linux-gnu.tar.gz") == Platform("x86_64", "linux")
    end

    @testset "get_github_author_login" begin
        gh_auth = Wizard.github_auth(;allow_anonymous=true)
        @test get_github_author_login("JuliaPackaging/Yggdrasil", "invalid_hash"; gh_auth) === nothing
        @test get_github_author_login("JuliaPackaging/Yggdrasil", "815de56a4440f4e05333c5295d74f1dc9b73ebe3"; gh_auth) === nothing
        if gh_auth != GitHub.AnonymousAuth()
            @test get_github_author_login("JuliaPackaging/Yggdrasil", "dea7c3fadad16281ead2427f7ab9b32f1c8cb664"; gh_auth) === "Pangoraw"
        end
    end
end

@testset "JLLs - building" begin
    mktempdir() do build_path
        name = "libfoo"
        version = v"1.0.0"
        sources = [DirectorySource(build_tests_dir)]
        # Build for this platform and a platform that isn't this one for sure:
        # FreeBSD.
        freebsd = Platform("x86_64", "freebsd")
        platforms = [platform, freebsd]
        # We depend on Zlib_jll only on the host platform, but not on FreeBSD
        dependencies = [
            Dependency("Zlib_jll"; platforms=[platform]),
            RuntimeDependency("Preferences"; top_level=true)
        ]
        # Augment platform
        augment_platform_block = """
        using Base.BinaryPlatforms
        function augment_platform!(platform::Platform)
            platform["test"] = "enabled"
            return platform
        end
        """
        toplevel_block = """
        const toplevel_marker = 42
        toplevel_available() = is_available()
        const init_saw_toplevel = Ref{Union{Nothing,Int}}(nothing)
        """
        init_block = """
        init_saw_toplevel[] = toplevel_marker
        """
        # Julia compat.  Include Julia v1.6 to exercise the code path which forces lazy
        # artifacts when augmenting the platform
        julia_compat = "1.6"
        # The buffer where we'll write the JSON meta data
        buff = IOBuffer()

        # First: call `get_meta_json` twice, once for each platform, and write the
        # JSON meta data.  In this way we can test that merging multiple JSON
        # objects work correctly.
        for p in platforms
            dict = get_meta_json(
                name,
                version,
                sources,
                # Use a build script depending on the target platform.
                Sys.isfreebsd(p) ? libfoo_make_script : libfoo_meson_script,
                [p],
                # The products we expect to be build
                libfoo_products,
                dependencies;
                julia_compat,
                init_block,
                augment_platform_block,
                toplevel_block,
            )
            # Generate the JSON file
            println(buff, JSON.json(dict))
        end

        # Now build for real
        autobuild(
            build_path,
            name,
            version,
            sources,
            # Use the particular build script we're interested in
            libfoo_make_script,
            platforms,
            # The products we expect to be build
            libfoo_products,
            dependencies;
            # Run audit passes to make sure the library has the correct soname
            skip_audit=false,
        )

        withenv(
            "JULIA_PKG_DEVDIR" => joinpath(build_path, "devdir"),
            # Let's pretend to be in Yggdrasil, set the relevant environment
            # variables.
            "YGGDRASIL" => "true",
            "BUILD_SOURCEVERSION" => "0123456789abcdef0123456789abcdef01234567",
            "PROJECT" => "L/$(name)",
        ) do
            # What follows loosely mimics what we do to build JLL packages in
            # Yggdrasil.
            seekstart(buff)
            # There is one JSON object per line
            objs = [BinaryBuilder.JSON.parse(line; dicttype=Dict) for line in eachline(buff) if !isempty(line)]

            # Merging modifies `obj`, so let's keep an unmerged version around
            objs_unmerged = deepcopy(objs)

            # Merge the multiple outputs into one
            merged = BinaryBuilder.merge_json_objects(objs)
            BinaryBuilder.cleanup_merged_object!(merged)
            BinaryBuilder.cleanup_merged_object!.(objs_unmerged)
            @test merged["toplevel_block"] == toplevel_block

            # Determine build version
            name = merged["name"]
            version = merged["version"]
            # Filter out build-time dependencies that will not go into the dependencies of
            # the JLL packages.
            dependencies = Dependency[dep for dep in merged["dependencies"] if is_runtime_dependency(dep)]
            lazy_artifacts = merged["lazy_artifacts"]
            build_version = BinaryBuilder.get_next_wrapper_version(name, version)
            repo = "JuliaBinaryWrappers/$(name)_jll.jl"
            code_dir = BinaryBuilder.codedir(name)
            download_dir = joinpath(build_path, "products")

            # Skip init of the remote repository
            # Filter out build-time dependencies also here
            for json_obj in [merged, objs_unmerged...]
                json_obj["dependencies"] = Dependency[dep for dep in json_obj["dependencies"] if is_runtime_dependency(dep)]
            end

            tag = "$(name)-v$(build_version)"
            upload_prefix = "https://github.com/$(repo)/releases/download/$(tag)"

            # `autobuild` should have left its metadata next to each tarball, so that the
            # rebuild below can skip unpacking and re-hashing them
            for f in readdir(download_dir)
                (endswith(f, ".tar.gz") && !occursin("-logs.", f)) || continue
                @test isfile(joinpath(download_dir, BinaryBuilder.build_meta_path(f)))
            end

            # This loop over the unmerged objects necessary in the event that we have multiple packages being built by a single build_tarballs.jl
            for (i,json_obj) in enumerate(objs_unmerged)
                from_scratch = (i == 1)

                # A test to make sure merging objects and reading them back work
                # as expected.
                if json_obj["platforms"] == [Platform("x86_64", "freebsd")]
                    @test occursin("make install", json_obj["script"])
                else
                    @test occursin("MESON_TARGET_TOOLCHAIN", json_obj["script"])
                end

                BinaryBuilder.rebuild_jll_package(json_obj; download_dir, upload_prefix, verbose=false, from_scratch)
            end

            env_dir = joinpath(build_path, "foo")
            mkpath(env_dir)
            Pkg.activate(env_dir)
            Pkg.develop(PackageSpec(path=code_dir))
            @test isfile(joinpath(code_dir, ".pkg", "select_artifacts.jl"))
            @test read(joinpath(code_dir, ".pkg", "platform_augmentation.jl"), String) == augment_platform_block
            # Make sure the artifacts are lazy because we are augmenting the platform and
            # Julia compat includes versions before v1.7.
            artifacts_toml = TOML.parsefile(joinpath(code_dir, "Artifacts.toml"))
            for artifact in artifacts_toml["libfoo"]
                @test artifact["lazy"]
            end
            # Make sure we use Zlib_jll only in the wrapper for the host
            # platform and not the FreeBSD one.
            platform_wrapper = joinpath(code_dir, "src", "wrappers", triplet(platform) * ".jl")
            freebsd_wrapper = joinpath(code_dir, "src", "wrappers", triplet(freebsd) * ".jl")
            main_src = joinpath(code_dir, "src", name * "_jll.jl")
            @test contains(readchomp(platform_wrapper), "using Zlib_jll")
            @test !contains(readchomp(freebsd_wrapper), "using Zlib_jll")
            @test !contains(readchomp(platform_wrapper), "using Preferences")
            @test !contains(readchomp(freebsd_wrapper),  "using Preferences")
            main_source = readchomp(main_src)
            @test contains(main_source, "using Preferences")
            @test contains(main_source, toplevel_block)
            generate_main_file = findfirst("JLLWrappers.@generate_main_file(", main_source)
            toplevel_marker = findfirst("const toplevel_marker = 42", main_source)
            @test !isnothing(generate_main_file)
            @test !isnothing(toplevel_marker)
            if !isnothing(generate_main_file) && !isnothing(toplevel_marker)
                @test first(generate_main_file) < first(toplevel_marker)
            end
            # Load JLL package and run some actual code from it.
            @eval TestJLL using libfoo_jll
            @test 6.08 ≈ @eval TestJLL ccall((:foo, libfoo), Cdouble, (Cdouble, Cdouble), 2.3, 4.5)
            @test @eval TestJLL libfoo_jll.is_available()
            @test (@eval TestJLL libfoo_jll.toplevel_marker) == 42
            @test @eval TestJLL libfoo_jll.toplevel_available()
            @test (@eval TestJLL libfoo_jll.init_saw_toplevel[]) == 42

            # Toplevel definitions must also be available when no wrapper matches the host.
            freebsd_obj = only(obj for obj in objs_unmerged if obj["platforms"] == [freebsd])
            unavailable_name = "libfoo_unavailable"
            unavailable_code_dir = joinpath(build_path, "unavailable_jll")
            BinaryBuilder.rebuild_jll_package(
                unavailable_name,
                build_version,
                freebsd_obj["sources"],
                freebsd_obj["platforms"],
                freebsd_obj["products"],
                freebsd_obj["dependencies"],
                download_dir,
                upload_prefix;
                code_dir = unavailable_code_dir,
                julia_compat,
                init_block,
                augment_platform_block,
                toplevel_block,
            )
            Pkg.develop(PackageSpec(path=unavailable_code_dir))
            @eval TestJLL using libfoo_unavailable_jll
            @test !(@eval TestJLL libfoo_unavailable_jll.is_available())
            @test (@eval TestJLL libfoo_unavailable_jll.toplevel_marker) == 42
            @test !(@eval TestJLL libfoo_unavailable_jll.toplevel_available())
        end
    end
end

@testset "JLLs - product order" begin
    # products are initialized in the order they are listed in the recipe, which matters
    # for libraries that depend on each other without an rpath.
    products = Product[
        LibraryProduct("libqux", :libqux),
        LibraryProduct("libbar", :libbar),
        ExecutableProduct("baz", :baz),
        LibraryProduct("libfoo", :libfoo),
    ]
    products_info = Dict{Product,Any}()
    for p in products
        name = p isa LibraryProduct ? first(p.libnames) : first(p.binnames)
        products_info[p] = Dict("path" => "lib/$(name).so", "soname" => "$(name).so.1")
    end
    platform = Platform("x86_64", "linux")
    build_output_meta = Dict(platform => ("qux.tar.gz", "0"^64, Base.SHA1("0"^40), products_info))
    mktempdir() do code_dir
        BinaryBuilder.build_jll_package("qux", v"1.0.0", [], code_dir, build_output_meta,
                                        Dependency[], "https://example.com"; products)
        wrapper = read(joinpath(code_dir, "src", "wrappers", "$(triplet(platform)).jl"), String)
        declarations = [m.captures[1] for m in eachmatch(r"@declare_\w+_product\((\w+)", wrapper)]
        @test declarations == ["libqux", "libbar", "baz", "libfoo"]
        inits = [m.captures[1] for m in eachmatch(r"@init_\w+_product\(\s*(\w+)", wrapper)]
        @test inits == ["libqux", "libbar", "baz", "libfoo"]
    end

    # the order also survives the `--meta-json` round trip used by Yggdrasil's CI, where
    # the objects of several `build_tarballs` invocations are merged before packaging.
    meta = BinaryBuilder.get_meta_json("qux", v"1.0.0", AbstractSource[], "", [platform], products, Dependency[])
    obj = JSON.parse(sprint(JSON.print, meta); dicttype=Dict)
    merged = BinaryBuilder.merge_json_objects([deepcopy(obj), obj])
    BinaryBuilder.cleanup_merged_object!(merged)
    @test string.(variable_name.(merged["products"])) == ["libqux", "libbar", "baz", "libfoo"]
end

@testset "JLLs - reused tarballs" begin
    products = Product[LibraryProduct("libfoo", :libfoo)]
    linux = Platform("x86_64", "linux")
    macos = Platform("aarch64", "macos")
    products_info = Dict{Product,Any}(products[1] => Dict("path" => "lib/libfoo.so", "soname" => "libfoo.so"))
    fresh_hash = Base.SHA1("1"^40)
    reused_hash = Base.SHA1("2"^40)
    upload_prefix = "https://github.com/JuliaBinaryWrappers/Foo_jll.jl/releases/download/Foo-v1.1.0+0"
    reused_url = "https://github.com/JuliaBinaryWrappers/Foo_jll.jl/releases/download/Foo-v1.0.0+0/Foo.v1.0.0.$(triplet(macos)).tar.gz"

    mktempdir() do dir
        download_dir = mkpath(joinpath(dir, "download"))
        meta_dir = mkpath(joinpath(dir, "meta"))
        code_dir = joinpath(dir, "code")

        # This release builds the Linux tarball, and reuses the macOS one from v1.0.0, of
        # which only the sidecar is around.
        fresh = joinpath(download_dir, "Foo.v1.1.0.$(triplet(linux)).tar.gz")
        write(fresh, "fresh")
        BinaryBuilder.write_build_meta(joinpath(meta_dir, basename(fresh)), open(io -> bytes2hex(sha256(io)), fresh),
                         fresh_hash, products_info)
        BinaryBuilder.write_build_meta(joinpath(meta_dir, basename(reused_url)), "3"^64, reused_hash, products_info)

        rebuild(reused_urls) = BinaryBuilder.rebuild_jll_package(
            "Foo", v"1.1.0", AbstractSource[], [linux, macos], products, Dependency[],
            download_dir, upload_prefix; code_dir, build_meta_dir=meta_dir, reused_urls)

        rebuild([reused_url])
        artifacts = TOML.parsefile(joinpath(code_dir, "Artifacts.toml"))["Foo"]
        by_os = Dict(a["os"] => a for a in artifacts)
        @test only(by_os["linux"]["download"])["url"] == "$(upload_prefix)/$(basename(fresh))"
        @test by_os["linux"]["git-tree-sha1"] == bytes2hex(fresh_hash.bytes)
        @test only(by_os["macos"]["download"])["url"] == reused_url
        @test only(by_os["macos"]["download"])["sha256"] == "3"^64
        @test by_os["macos"]["git-tree-sha1"] == bytes2hex(reused_hash.bytes)
        @test isfile(joinpath(code_dir, "src", "wrappers", "$(triplet(macos)).jl"))

        # Without the reused tarball, the release is incomplete
        @test_throws ErrorException("Incomplete JLL release!  Could not find tarball for $(triplet(macos))") rebuild(String[])

        # A platform can't be both rebuilt and reused
        linux_url = "https://github.com/JuliaBinaryWrappers/Foo_jll.jl/releases/download/Foo-v1.0.0+0/Foo.v1.0.0.$(triplet(linux)).tar.gz"
        @test_throws_msg r"both rebuilt .* and reused" rebuild([reused_url, linux_url])

        @test_throws_msg r"reused from both" rebuild([reused_url, replace(reused_url, "Foo-v1.0.0" => "Foo-v0.9.0")])
        @test_throws_msg r"not an https:// URL" rebuild([replace(reused_url, "https://" => "http://")])

        # The dictionary method, as called from Yggdrasil with a meta-json object
        obj = Dict("name" => "Foo", "version" => v"1.1.0", "sources" => AbstractSource[],
                   "platforms" => [linux, macos], "products" => products, "dependencies" => Dependency[])
        # That method has no `code_dir` argument, so redirect the default
        old_devdir = BinaryBuilder.devdir[]
        BinaryBuilder.devdir[] = joinpath(dir, "devdir")
        try
            BinaryBuilder.rebuild_jll_package(obj; download_dir, build_meta_dir=meta_dir, upload_prefix,
                                              build_version=v"1.1.0", reused_urls=Any[reused_url])
            artifacts = TOML.parsefile(joinpath(BinaryBuilder.codedir("Foo"), "Artifacts.toml"))["Foo"]
            @test only(only(a["download"])["url"] for a in artifacts if a["os"] == "macos") == reused_url
        finally
            BinaryBuilder.devdir[] = old_devdir
        end

        # A reused tarball needs its sidecar, there is nothing to unpack
        rm(joinpath(meta_dir, BinaryBuilder.build_meta_path(basename(reused_url))))
        @test_throws_msg r"No usable build metadata" rebuild([reused_url])
    end

    # A rebuilt FreeBSD tarball still named after the OS version conflicts with a reused
    # one that isn't
    mktempdir() do dir
        freebsd = Platform("x86_64", "freebsd")
        write(joinpath(dir, "Foo.v1.1.0.x86_64-unknown-freebsd11.1.tar.gz"), "fresh")
        url = "https://github.com/JuliaBinaryWrappers/Foo_jll.jl/releases/download/Foo-v1.0.0+0/Foo.v1.0.0.x86_64-unknown-freebsd.tar.gz"
        @test_throws_msg r"both rebuilt .* and reused" BinaryBuilder.rebuild_jll_package(
            "Foo", v"1.1.0", AbstractSource[], [freebsd], products, Dependency[], dir,
            "https://example.com"; code_dir=joinpath(dir, "code"), reused_urls=[url])
    end
end

@testset "JLLs - from meta-json, registered locally" begin
    products = Product[LibraryProduct("libfoo", :libfoo)]
    linux = Platform("x86_64", "linux")
    macos = Platform("aarch64", "macos")
    products_info = Dict{Product,Any}(products[1] => Dict("path" => "lib/libfoo.so", "soname" => "libfoo.so"))
    upload_prefix = "https://github.com/JuliaBinaryWrappers/Foo_jll.jl/releases/download/Foo-v1.1.0+0"
    build_version = v"1.1.0+0"
    git_identity = ("GIT_AUTHOR_NAME" => "BB", "GIT_AUTHOR_EMAIL" => "bb@example.com",
                    "GIT_COMMITTER_NAME" => "BB", "GIT_COMMITTER_EMAIL" => "bb@example.com")
    # A registry to clone, holding the packages given as `uuid => name`
    function make_registry(path, packages)
        mkpath(path)
        open(joinpath(path, "Registry.toml"), "w") do io
            println(io, "name = \"Test\"\nuuid = \"$(uuid4())\"\n\n[packages]")
            for (uuid, name) in packages
                println(io, "$(uuid) = { name = \"$(name)\", path = \"$(name)\" }")
            end
        end
        withenv(git_identity...) do
            run(`git -C $(path) init -q`)
            run(`git -C $(path) add Registry.toml`)
            run(`git -C $(path) commit -q -m init`)
        end
        return path
    end

    mktempdir() do dir
        download_dir = mkpath(joinpath(dir, "download"))
        code_dir = joinpath(dir, "code")
        for platform in (linux, macos)
            tarball = joinpath(download_dir, "Foo.v1.1.0.$(triplet(platform)).tar.gz")
            write(tarball, triplet(platform))
            BinaryBuilder.write_build_meta(tarball, open(io -> bytes2hex(sha256(io)), tarball),
                                           Base.SHA1(Sys.islinux(platform) ? "1"^40 : "2"^40), products_info)
        end

        # A recipe that calls `build_tarballs()` twice, each time with a dependency of its own
        meta_json = joinpath(dir, "meta.json")
        meta(platform, dependencies; kwargs...) = BinaryBuilder.JSON.json(BinaryBuilder.get_meta_json(
            "Foo", v"1.1.0", AbstractSource[], "", [platform], products, dependencies; julia_compat="1.6", kwargs...))
        write(meta_json, meta(linux, [Dependency("Zlib_jll")]), "\n\n",
              meta(macos, [RuntimeDependency("Top_jll"; top_level=true)]), "\n")
        objs, merged = BinaryBuilder.load_meta_json(meta_json)
        @test [obj["platforms"] for obj in objs] == [[linux], [macos]]
        @test merged["platforms"] == [linux, macos]
        @test merged["version"] == v"1.1.0"
        @test getname.(merged["dependencies"]) == ["Zlib_jll", "Top_jll"]

        rebuild(; kwargs...) = BinaryBuilder.rebuild_jll_package(objs; download_dir, upload_prefix, build_version, code_dir, kwargs...)
        artifact_oses() = sort([a["os"] for a in TOML.parsefile(joinpath(code_dir, "Artifacts.toml"))["Foo"]])
        @test rebuild() == build_version
        @test artifact_oses() == ["linux", "macos"]
        # The files shared by all platforms list the dependencies of every call, while
        # each wrapper only uses those of its own call
        shared_files() = [read(joinpath(code_dir, file), String) for file in ("Project.toml", joinpath("src", "Foo_jll.jl"))]
        shared = shared_files()
        project = TOML.parsefile(joinpath(code_dir, "Project.toml"))
        @test project["version"] == "1.1.0+0"
        @test haskey(project["deps"], "Zlib_jll")
        @test haskey(project["deps"], "Top_jll")
        @test occursin("using Top_jll", shared[2])
        @test occursin("Zlib_jll", read(joinpath(code_dir, "src", "wrappers", "$(triplet(linux)).jl"), String))
        @test !occursin("Zlib_jll", read(joinpath(code_dir, "src", "wrappers", "$(triplet(macos)).jl"), String))

        # Selecting a subset of the platforms leaves the shared files unchanged
        for (platform_filter, os) in (Sys.islinux => "linux", Sys.isapple => "macos")
            rebuild(; platform_filter)
            @test artifact_oses() == [os]
            @test readdir(joinpath(code_dir, "src", "wrappers")) == ["$(triplet(os == "linux" ? linux : macos)).jl"]
            @test shared_files() == shared
        end
        rebuild()
        @test_throws_msg r"No platform of Foo was selected" rebuild(; platform_filter = Sys.iswindows)

        # Register it in a clone of a registry, with the dependencies of all calls
        jllwrappers = "692b3bcd-3c85-4b1f-b108-f13ce0eb3210" => "JLLWrappers"
        registry_url = make_registry(joinpath(dir, "registry"), [jllwrappers, string(BinaryBuilder.jll_uuid("Top_jll")) => "Top_jll"])
        # No git identity is needed, and the clone is named after the registry's UUID,
        # even when the URL is written with a trailing slash
        registry_cache = joinpath(dir, "cache")
        registry = withenv("GIT_CONFIG_GLOBAL" => devnull, "GIT_CONFIG_NOSYSTEM" => "1") do
            BinaryBuilder.register_jll(merged, build_version; code_dir, push=false, registry_cache,
                                       registry_url = registry_url * "/")
        end
        @test dirname(registry) == registry_cache
        @test basename(registry) == TOML.parsefile(joinpath(registry_url, "Registry.toml"))["uuid"]
        package = joinpath(registry, "jll", "F", "Foo_jll")
        versions = TOML.parsefile(joinpath(package, "Versions.toml"))
        @test versions["1.1.0+0"]["git-tree-sha1"] == bytes2hex(Pkg.GitTools.tree_hash(code_dir))
        deps = only(values(TOML.parsefile(joinpath(package, "Deps.toml"))))
        @test haskey(deps, "Zlib_jll") && haskey(deps, "Top_jll")
        # The registered dependencies are all in the package's `Project.toml`
        @test issubset(keys(deps), keys(project["deps"]))
        @test only(values(TOML.parsefile(joinpath(package, "Compat.toml"))))["julia"] == "1.6.0-1"
        # The registry that was cloned is untouched
        @test !ispath(joinpath(registry_url, "jll"))

        # A failed registration throws
        empty_registry = make_registry(joinpath(dir, "empty_registry"), [])
        @test_throws_msg r"Cannot register Foo_jll" BinaryBuilder.register_jll(
            merged, build_version; code_dir, push=false, registry_url=empty_registry, registry_cache)
        # The clone of the first registry, in the same cache, is still there
        @test isfile(joinpath(package, "Versions.toml"))

        # Calls that disagree on the options behind the shared files cannot be generated or registered
        write(meta_json, meta(linux, Dependency[]), "\n", meta(macos, Dependency[]; lazy_artifacts=true), "\n")
        objs, merged = BinaryBuilder.load_meta_json(meta_json)
        @test_throws_msg r"differ in their options" rebuild()
        @test_throws_msg r"differ in `lazy_artifacts`" BinaryBuilder.register_jll(merged, build_version; code_dir, push=false)
    end
end

@testset "JLLs - build options in meta-json" begin
    mktempdir() do dir
        cd(dir) do
            meta_path = joinpath(dir, "meta.json")
            build_tarballs(["--meta-json=$(meta_path)"], "Foo", v"1.0.0", AbstractSource[], "true",
                           [Platform("x86_64", "linux")], Product[], Dependency[];
                           preferred_gcc_version=v"9", compilers=[:c, :rust], skip_audit=true,
                           augment_platform_block="# augment", init_block="# init")
            options = JSON.parsefile(meta_path)["build_options"]
            @test options == Dict(
                "preferred_gcc_version" => repr(v"9"),
                "compilers" => repr([:c, :rust]),
                "skip_audit" => "true",
                "compression_format" => repr("gzip"),
            )
        end
    end
end
