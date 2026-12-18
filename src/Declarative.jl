"""
    load_meta_json(path::AbstractString) -> (objs, merged)

Read the build metadata that `build_tarballs.jl --meta-json=<path>` wrote: one JSON object
per `build_tarballs()` call of the recipe.

Return `objs`, the metadata of each call, and `merged`, the metadata of all calls merged
into one.  In both, the sources, dependencies, products and platforms are Julia objects
again.  Pass `objs` to [`rebuild_jll_package`](@ref) and `merged` to [`register_jll`](@ref).
"""
function load_meta_json(path::AbstractString)
    objs = [JSON.parse(line; dicttype=Dict) for line in eachline(path) if !isempty(strip(line))]
    isempty(objs) && error("$(path) holds no build metadata")
    # `merge_json_objects` mutates its input, so merge a copy
    merged = cleanup_merged_object!(merge_json_objects(deepcopy(objs)))
    return cleanup_merged_object!.(objs), merged
end

# merge multiple JSON objects garnered via `--meta-json`
function merge_json_objects(objs::Vector)
    merged = Dict()
    for obj in objs
        for k in keys(obj)
            if !haskey(merged, k)
                merged[k] = obj[k]
            else
                if merged[k] != obj[k]
                    if !isa(merged[k], Array)
                        merged[k] = [merged[k]]
                    end

                    if isa(obj[k], Array)
                        append!(merged[k], obj[k])
                    else
                        push!(merged[k], obj[k])
                    end
                    merged[k] = unique(merged[k])
                end
            end
        end
    end
    return merged
end

# Fix various things that go wrong with the JSON translation
function cleanup_merged_object!(meta::Dict)
    # Turn `source` values back into AbstractSource's
    meta["sources"] = sourcify.(meta["sources"])

    # Turn `dependencies` back into AbstractDependency's
    meta["dependencies"] = dependencify.(meta["dependencies"])

    # Turn `version` back into a VersionNumber (not a string)
    meta["version"] = VersionNumber(meta["version"])

    # Reconstruct our `Product`s
    function reconstruct_product(p::Dict)
        if p["type"] == "exe"
            return ExecutableProduct(p)
        elseif p["type"] == "lib"
            return LibraryProduct(p)
        elseif p["type"] == "framework"
            return FrameworkProduct(p)
        elseif p["type"] == "file"
            return FileProduct(p)
        else
            error("Unknown product type $(p["type"])")
        end
    end
    meta["products"] = Product[reconstruct_product(p) for p in meta["products"]]

    if haskey(meta, "platforms")
        # Convert platforms back to actual Platform objects
        meta["platforms"] = [parse(Platform, p) for p in meta["platforms"]]
    else
        # If the key isn't there it's because this is a platform-independent
        # build, so use `AnyPlatform()`.
        meta["platforms"] = [AnyPlatform()]
    end

    # Return the cleaned-up meta for fun
    return meta
end
