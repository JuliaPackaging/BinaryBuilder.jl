# Environment Variables

`BinaryBuilder.jl` supports multiple environment variables to modify its behavior globally:

* `BINARYBUILDER_STORAGE_DIR`: the directory where `BinaryBuilder.jl` keeps downloaded sources, cached git clones and the `ccache` cache.  By default this is a scratch space of `BinaryBuilderBase.jl`.  The compiler shards are installed as Julia artifacts, in the depot.

* `BINARYBUILDER_AUTOMATIC_APPLE`: when set to `true`, this automatically agrees to the Apple macOS SDK license agreement, enabling the building of binary objects for macOS systems.

* `BINARYBUILDER_USE_SQUASHFS`: when set to `true`, this uses `.squashfs` images instead of tarballs to download cross-compiler shards.  This consumes significantly less space on-disk and boasts a modest reduction in download size as well, but requires `sudo` on the local machine to mount the `.squashfs` images.  This is the default when using the "privileged" runner.

* `BINARYBUILDER_RUNNER`: When set to a runner string, alters the execution engine that `BinaryBuilder.jl` will use to wrap the build process in a sandbox.  Valid values are one of `"userns"`, `"privileged"` and `"docker"`.  If not given, `BinaryBuilder.jl` will do its best to guess.

* `BINARYBUILDER_ALLOW_ECRYPTFS`: When set to `true`, this allows the mounting of rootfs/shard/workspace directories from within encrypted mounts.  This is disabled by default, as at the time of writing, this triggers kernel bugs.  To avoid these kernel bugs on a system where e.g. the home directory has been encrypted, set `BINARYBUILDER_STORAGE_DIR` to a path outside of the encrypted home directory, and build from a directory outside of it too.

* `BINARYBUILDER_USE_CCACHE`: When set to `true`, this causes a `/root/.ccache` volume to be mounted within the build environment, and the C and C++ compiler wrappers to run the compilers through `ccache`.  This can significantly accelerate rebuilds of the same package on the same host.  Note that `ccache` will, by default, store 5G of cached data.

* `BINARYBUILDER_CCACHE_DIR`: the directory on the host mounted as the `ccache` cache.  Defaults to the `ccache` directory inside the storage directory.

* `BINARYBUILDER_CLONES_DIR`: the directory where bare clones of the sources given as `GitSource` are cached.  Defaults to `downloads/clones` inside the storage directory.  It can be shared between concurrent builds.

* `BINARYBUILDER_NPROC`: Overrides the value of the environment variable `${nproc}` set during a build, see [Automatic environment variables](@ref).

* `BINARYBUILDER_GHR_CONCURRENCY`: the number of parallel uploads used to upload tarballs to GitHub releases with `--deploy`.  Defaults to the number of CPU threads.
