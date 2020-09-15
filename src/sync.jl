function shutter_sync_edges(syncdata, shutter_thr = 0.1, sync_thr = 0.1)
    shutter_edges = find_shutter_edges(syncdata, shutter_thr)
    isempty(shutter_edges) && error("Did not find a shutter edge, check threshold")
    sync_edges = find_sync_edges(syncdata, sync_thr)
    return shutter_edges, sync_edges
end

"""
    video_sync_alignment(shutter_edges::Vector{Int},
                         sync_edges::Vector{Int},
                         exposed_ranges::Vector{UnitRange{Int}},
                         framerate::AbstractFloat;
                         fs_sync::Float64 = 48000.0,
                         skip_exposures::Int = 0,
                         shutter_skip_frames::Int = 1) -> Union{Nothing, Float64}

    video_sync_alignment(syncdata::Matrix{Float64}, ...;
                         shutter_thr = 0.1, sync_thr = 0.1, ...)


Find the seconds of delay between the start of the sync file and the start of
the video file. Negative values indicate that the sync file starts after the
video file. If `skip_exposures` is the same or greater than the number of
exposures, then returns nothing.
"""
function video_sync_alignment(shutter_edges::AbstractVector{<:Integer},
                              sync_edges::AbstractVector{<:Integer},
                              exposed_ranges::AbstractVector{<:AbstractRange{<:Integer}},
                              framerate::Number;
                              fs_sync::Number = 48000.0,
                              skip_exposures::Integer = 0,
                              shutter_skip_frames::Integer = 1)

    if skip_exposures < 0
        throw(ArgumentError("skip_exposures must be non-negative"))
    end
    if isempty(shutter_edges)
        throw(ArgumentError("shutter_edges must not be empty"))
    end
    # Find the time from the beginning of the original video file of the first
    # exposed frame that can be sync'd
    nexposed = length(exposed_ranges)
    first_sync_exposure_no = 1 + skip_exposures
    first_sync_exposure_no > nexposed && return
    video_exposure_time = ndx_to_t(first(exposed_ranges[first_sync_exposure_no]),
                                   framerate)

    shutter_ndx = shutter_edges[1]

    # Find the time from the beginning of the sync file of the corresponding
    # shutter opening, and use it to find when the sync file starts, relative to
    # the start of the video file.
    if !isempty(sync_edges)
        sync_shutter_no = searchsortedfirst(sync_edges, shutter_ndx)
        sync_exposure_no = sync_shutter_no + shutter_skip_frames
        sync_exposure_time = ndx_to_t(sync_edges[sync_exposure_no], fs_sync)
        rel_sync_start_time = sync_exposure_time - video_exposure_time
    else # cannot work with sync, due to experimental error it is empty
        shutter_open_time = ndx_to_t(shutter_ndx, fs_sync)
        shutter_exposure_time = shutter_open_time + shutter_skip_frames / framerate
        rel_sync_start_time = shutter_exposure_time - video_exposure_time
    end

    return rel_sync_start_time
end

function video_sync_alignment(syncdata::AbstractMatrix{<:AbstractFloat},
                              args...; shutter_thr = 0.1, sync_thr = 0.1,
                              fs_sync = 48000.0, kwargs...)
    shutter_edges, sync_edges = shutter_sync_edges(syncdata, shutter_thr, sync_thr)
    video_sync_alignment(shutter_edges, sync_edges, args...; kwargs...)
end

function triplet_sync_info(vfname, sfname, tfname;
                           fs_sync = 48000.0, shutter_thr = 0.1, sync_thr = 0.1,
                           exposure_thr = 0.014, x = :, y = :,
                           framerate_precision = 1//100, kwargs...)
    ts = open_utinstants(tfname)
    ts_outlier_ratio = maximum(ts) / median(ts)

    syncdata = open_audio_sync(sfname)
    shutter_edges, sync_edges = shutter_sync_edges(syncdata, shutter_thr, sync_thr)
    isempty(sync_edges) && error("Could not find sync edges")
    framerate = measure_framerate(sync_edges, fs_sync, framerate_precision)

    intensities = streaming_intensities(vfname, x, y)
    exposed_ranges = indices_above_thresh(intensities, exposure_thr)

    rel_sync_start_time = video_sync_alignment(shutter_edges, sync_edges,
                                               exposed_ranges, framerate,
                                               fs_sync = fs_sync, kwargs...)

    return rel_sync_start_time, framerate, ts_outlier_ratio
end

function sync_triplets(trips; kwargs...)
    nt = length(trips)
    vid_offsets = Vector{Float64}(undef, nt)
    ts_outlier_ratios = similar(vid_offsets)
    framerates = Vector{Rational{Int}}(undef, nt)
    for (i, (vf, sf, tf)) in enumerate(trips)
        @inbounds vid_offsets[i], framerates[i], ts_outlier_ratios[i] =
            triplet_sync_info(vf, sf, tf; kwargs...)
    end
    return vid_offsets, framerates, ts_outlier_ratios
end
