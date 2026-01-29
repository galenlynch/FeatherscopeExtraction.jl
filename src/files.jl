const FEATHER_VIDEO_REG = r"videoOut_(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})T(?<hours>\d{2})_(?<minutes>\d{2})_(?<seconds>\d{2}).avi"

const FEATHER_SYNC_REG = r"audioOut_(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})T(?<hours>\d{2})_(?<minutes>\d{2})_(?<seconds>\d{2})(?:\.(?<fractional>\d+))?(?<tz>[+-]\d{2}_\d{2})"

const FEATHER_TS_REG = r"timestampsOut_(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})T(?<hours>\d{2})_(?<minutes>\d{2})_(?<seconds>\d{2})(?:\.(?<fractional>\d+)-04_00)?"

@enum FeatherFile video sync timestamp

mutable struct FileSet{T}
    files::Vector{T}
    dts::Vector{DateTime}
    f_dt_pairs::Dict{DateTime, T}
end

FileSet{T}() where T = FileSet(Vector{T}(), Vector{DateTime}(),
                               Dict{DateTime, T}())

function sync_searchreg(m::RegexMatch)
    Regex("audioOut_$(m[1])-$(m[2])-$(m[3])T$(m[4])_$(m[5])_$(m[6])")
end

function vid_datetime(m::RegexMatch)
    timeparts = ntuple(i -> parse(Int, m.captures[i]), Val(6))
    DateTime(timeparts...)
end

function sync_ts_datetime(m::RegexMatch)
    timeparts = ntuple(i -> parse(Int, m.captures[i]), Val(6))
    if m[:fractional] === nothing
        rnd_millis = 0
        rnd_secs = 0
    else
        frac_sec = parse(Float32, "0." * m[:fractional])
        raw_millis = round(Int, frac_sec * 1000)
        rnd_secs, rnd_millis = divrem(raw_millis, 1000)
    end
    tmp_dt = DateTime(timeparts..., rnd_millis)
    tmp_dt + Second(rnd_secs)
end

sync_ts_datetime(s::AbstractString) = sync_ts_datetime(match(FEATHER_SYNC_REG, s))

"""
Utility function for `file_triplets`. Add a match to the appropriate arrays and
dict if its time is novel. Otherwise, add it to the unmatched array.
"""
function add_match!(d, arr, dtarr, unmatched, dt, f)
    existing = get(d, dt, nothing)
    if existing === nothing
        push!(arr, f)
        push!(dtarr, dt)
        d[dt] = f
    else
        push!(unmatched, f)
        @warn "$f and $existing are ambiguous: ignoring $f"
    end
end

add_match!(fs::FileSet, unmatched, dt, f) = add_match!(fs.f_dt_pairs, fs.files,
                                                       fs.dts, unmatched, dt, f)

function sortset!(fs::FileSet)
    sp = sortperm(fs.dts)
    fs.files = fs.files[sp]
    fs.dts = fs.dts[sp]
    fs
end

function find_matchset(dts, dt, millis)
    upper = dt + millis
    upper_ndx = searchsortedlast(dts, upper)
    pos = upper_ndx
    while pos > 0 && abs(dts[pos] - dt) <= millis
        pos -= 1
    end
    lower_ndx = pos + 1
    return lower_ndx:upper_ndx
end

function resolve_matchset!(consumed, ts, matches, f, dt)
    if length(matches) == 1
        selno = matches[1]
    else
        @warn "Multiple timestamp matches for $f: $(ts.files[matches])"
        match_ndx = argmin(abs(view(ts.dts, matches) .- dt))
        selno = matches[match_ndx]
    end
    push!(consumed, selno)
    return ts.files[selno]
end

function add_unmatched!(unmatched, ts, consumed)
    for (i, f) in enumerate(ts.files)
        if !in(i, consumed)
            push!(unmatched, f)
        end
    end
    unmatched
end

function make_consumed_bitset(nfiles)
    consumed = BitSet()
    sizehint!(consumed, nfiles)
    consumed
end

"""
    file_triplets(all_files::Vector{String} = readdir(), tol_millis::Int = 300) ->
        triplets::Vector{Union{NTuple{3, String}, Tuple{String, String, Nothing}}},
        unmatched::Vector{String}

    file_triplets(indir::String, ...)

Sort through a list of files, `all_files`, and match video files to sync and
timestamp files by the date and time implied by their file names. Files will
be matched together if their date and times are within `tol_millis` milliseconds
of each other. Matched groups of files will be returned in an array of
(vid, sync, timestamp) tuples, `triplets`, where both the vid and sync files
must be present, but the timestamp file may be missing, in which case it will be
`nothing`. Files of the same kind that have the same date and time are
ambiguous, and only the first such file will be retained. A warning message will
be shown for each ambiguous pair of files.

Files that do not match will be placed in `unmatched`, along with redundant
files.

Alternatively, a directory to read, `indir`, can be specified in which case the
returned paths will begin with `indir`.
"""
function file_triplets(all_files::AbstractVector{T} = readdir(),
                       tol_millis::Integer = 300) where T<: AbstractString
    # FileSets for each file type
    vidset = FileSet{T}()
    syncset = FileSet{T}()
    tsset = FileSet{T}()
    # Bucket of files that have no match
    unmatched = Vector{T}()
    # Loop over files and sort them into FileSets
    for f in all_files
        m = match(FEATHER_VIDEO_REG, f)
        if m === nothing
            m = match(FEATHER_SYNC_REG, f)
            if m === nothing
                m = match(FEATHER_TS_REG, f)
                if m === nothing
                    # Out of alternatives
                    push!(unmatched, f)
                else
                    dt = sync_ts_datetime(m)
                    add_match!(tsset, unmatched, dt, f)
                end
            else
                dt = sync_ts_datetime(m)
                add_match!(syncset, unmatched, dt, f)
            end
        else
            dt = vid_datetime(m)
            add_match!(vidset, unmatched, dt, f)
        end
    end

    # Sort lists
    for fs in (vidset, syncset, tsset)
        sortset!(fs)
    end

    # List of matched pairs, allowing timestamps to be nothing
    # tuples are (vid, sync, ts)
    filepairs = Vector{Union{NTuple{3, T}, Tuple{T, T, Nothing}}}()
    # Loop over sync files, and use their datetimes to find matching vid and
    # timestamp files. Mark used files as we go, so we can determine which were
    # never used.
    millis = Millisecond(tol_millis)
    consumed_ts = make_consumed_bitset(length(tsset.files))
    consumed_vids = make_consumed_bitset(length(vidset.files))
    for (i, f) in enumerate(syncset.files)
        @inbounds dt = syncset.dts[i]

        # I think the 'noise' model at play is some delay between when the
        # file-writing nodes actually start, which is then truncated to second
        # precision by the video node.
        #
        # Therefore, I take the time of the sync file, find the 'slop' range
        # introduced by the delay, and truncate the edges of that range to
        # seconds. I then search over the possible (second precision) datetimes
        # that correspond to possible video files.

        # range of possible times
        lower = floor(dt - millis, Second)
        upper = floor(dt + millis, Second)
        nsecs = (Second(upper - lower) + Second(1)).value

        # use lookup table to determine which of these times have a video file
        vidmatches = Vector{T}()
        for offno = 0:(nsecs - 1)
            qdt = lower + Second(offno)
            vidf = get(vidset.f_dt_pairs, qdt, nothing)
            if vidf !== nothing
                push!(vidmatches, vidf)
            end
        end

        # determine which of the possible video matches is the best fit
        nvidmatch = length(vidmatches)
        if nvidmatch == 0
            push!(unmatched, f)
        else
            if nvidmatch == 1
                vidf = vidmatches[1]
            else
                @warn "Multiple possible videos for $f: $vidmatches"
                qdt = floor(dt, Second)
                vidf = get(vidset.f_dt_pairs, qdt, nothing)
                if vidf === nothing
                    error("The obvious choice isn't there, think of something better")
                end
            end
            vidno = searchsortedfirst(vidset.files, vidf)
            push!(consumed_vids, vidno)

            # Finally, try to match the timestamps if we've come this far
            tsmatches = find_matchset(tsset.dts, dt, millis)
            if isempty(tsmatches)
                tsf = nothing
            else
                tsf = resolve_matchset!(consumed_ts, tsset, tsmatches, f, dt)
            end

            push!(filepairs, (vidf, f, tsf))
        end
    end

    # Empty leftover files into `unmatched`
    add_unmatched!(unmatched, vidset, consumed_vids)
    add_unmatched!(unmatched, tsset, consumed_ts)

    return filepairs, unmatched
end

file_triplets(indir::AbstractString, args...) =
    file_triplets(readdir(indir, join = true), args...)

"""
    determine_featherscope_filetype(inname::String) -> Union{Symbol, Nothing}

Determine what type of FeatherScope file `inname` is, if any. If `inname` is a
FeatherScope file, then returns either `:video`, `:sync`, or `:timestamp`
depending on the file type, otherwise returns `nothing`.
"""
determine_featherscope_filetype(inname::AbstractString) =
    occursin(FEATHER_VIDEO_REG, inname) ? video     :
    occursin(FEATHER_SYNC_REG,  inname) ? sync      :
    occursin(FEATHER_TS_REG,    inname) ? timestamp :
                                           nothing

function group_featherfiles(flist::AbstractVector{T}) where T<:AbstractString
    videos = Vector{T}()
    syncs = similar(videos)
    timestamps = similar(videos)
    for f in flist
        t = determine_featherscope_filetype(f)
        if t === nothing
            continue
        elseif t == video
            push!(videos, f)
        elseif t == sync
            push!(syncs, f)
        else
            push!(timestamps, f)
        end
    end
    return videos, syncs, timestamps
end
