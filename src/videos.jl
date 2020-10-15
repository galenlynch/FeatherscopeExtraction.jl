"""
    framedimensions(r::VideoReader) -> Union{Nothing, Tuple{Int, Int}}
    framedimensions(f::AbstractString)

Find the width and height of the first frame in a video, or return `nothing` if
the video is empty. Returns a tuple of `(width, height)`.
"""
function framedimensions(r::VideoReader)
    eof(r) && return
    img = read(r)
    height, width = size(img)
    return width, height
end

function framedimensions(f::AbstractString)
    r = openvideo(f)
    try
        framedimensions(r)
    finally
        close(r)
    end
end

function convert_featherscope_rgb(x::RGB{Normed{UInt8, 8}})
    lowbits = convert(UInt16, reinterpret(blue(x))) >>> 3
    highbits = convert(UInt16, reinterpret(green(x))) << 3
    return lowbits | highbits
end

function convert_featherscope_img!(outimg, inimg)
    size(outimg) == size(inimg) || throw(ArgumentError("Sizes are not the same"))
    @inbounds @simd ivdep for i in eachindex(inimg)
        outimg[i] = reinterpret(N6f10, convert_featherscope_rgb(inimg[i]))
    end
    outimg
end

function convert_featherscope_img!(outimg::PermutedDimsArray, inimg::PermutedDimsArray)
    convert_featherscope_img!(parent(outimg), parent(inimg))
end

function convert_featherscope_img(inimg)
    outimg = similar(inimg, N6f10)
    convert_featherscope_img!(outimg, inimg)
    return outimg
end

function convert_featherscope_img(inimg::PermutedDimsArray)
    outimg = convert_featherscope_img(parent(inimg))
    return PermutedDimsArray(outimg, (2, 1))
end

function convert_video_grayscale(
                                 input_fname,
                                 soutput_fname;
                                 fps = 30.0
                                 )
    inputvid = openvideo(VideoIO.open(input_fname))
    rawimg = VideoIO.read(inputvid)
    fheight, fwidth = size(rawimg)
    grayimg = convert_featherscope_img(rawimg)
    open(`ffmpeg
         -loglevel warning
         -y
         -f rawvideo
         -pix_fmt gray16le
         -s:v $(fwidth)x$(fheight)
         -r $fps
         -i pipe:0
         -map 0:v
         -vcodec rawvideo
         -pix_fmt gray16le
         $(output_fname)`, "w") do out
             write(out, rawview(parent(grayimg)))
             while !eof(inputvid)
                 read!(inputvid, rawimg)
                 convert_featherscope_img!(grayimg, rawimg)
                 write(out, rawview(parent(grayimg)))
             end
         end
end

function convert_video_grayscale_streaming(input_fname, output_fname, fps,
                                           props; scratch_dir = tempdir(),
                                           force = true)
    outputdir, _ = splitdir(output_fname)
    if !(isempty(outputdir) || isdir(outputdir))
        error("Cannot make $output_fname: $outputdir does not exist")
    end
    if !force && isfile(output_fname)
        error("File $output_fname already exists, use `force=true` to overwrite")
    end

    outs = frame_iter_preamble(input_fname, :, :)
    outs === nothing && return false
    inputvid, img_raw, roi_xr, roi_yr = outs
    graybuf = similar(img_raw, N6f10)
    writebuf = PermutedDimsArray(graybuf, (2, 1))
    encoder = prepareencoder(writebuf, framerate = fps,
                             AVCodecContextProperties = props)
    convert_featherscope_img!(graybuf, img_raw)
    mktemp(scratch_dir) do temppath, io
        frameno = 1
        appendencode!(encoder, io, writebuf, frameno)
        while !eof(inputvid)
            frameno += 1
            read!(inputvid, img_raw)
            convert_featherscope_img!(graybuf, img_raw)
            appendencode!(encoder, io, writebuf, frameno)
        end
        finishencode!(encoder, io)
        mux(temppath, output_fname, fps, deletestream = false)
    end
    return true
end


function countframes!(img_raw, inputvid, offset = 1)
    nframes = offset
    while !eof(inputvid)
        nframes += 1
        read!(inputvid, img_raw)
    end
    seekstart(inputvid)
    return nframes
end

function get_norm(roi_x, roi_y)
    npx = length(roi_x) * length(roi_y)
    norm = 1 / (reinterpret(N6f10(1)) * npx)
    return norm
end

function frame_iter_preamble(fname, roi_x, roi_y)
    r = openvideo(fname)
    eof(r) && return nothing
    framebuf_p = read(r)::PermutedDimsArray{RGB{Normed{UInt8,8}},2,(2, 1),(2, 1),Array{RGB{Normed{UInt8,8}},2}}
    img_raw = parent(framebuf_p)

    roi_xr, roi_yr = check_slices(img_raw, roi_x, roi_y)

    return r, img_raw, roi_xr, roi_yr
end

"""
    convert_feather_video_frames(input_fname; parentdir = tempdir())

converts a featherscope DIB RGB video into an array of grayscale images. if
`parentdir` is not empty and a valid directory, then the images will be
memory-mapped, otherwise they will be in memory.
"""
function convert_feather_video_frames(input_fname; parentdir = tempdir())
    outs = frame_iter_preamble(input_fname, :, :)
    outs === nothing && return Array{N6f10, 3}()
    inputvid, img_raw, roi_xr, roi_yr = outs
    img_width = length(roi_xr)
    img_height = length(roi_yr)
    nframes = get_number_frames(input_fname)
    nframes === nothing && error("Cointainer $input_fname does not report number of frames")

    if !isempty(parentdir) && isdir(parentdir)
        mpath, mio = mktemp(parentdir)
        imgs = mmap(mio, Array{N6f10, 3}, (img_width, img_height, nframes))
        close(mio)
        rm(mpath)
    else
        imgs = Array{N6f10, 3}(undef, img_width, img_height, nframes)
    end
    convert_featherscope_img!(view(imgs, :, :, 1), img_raw)
    for fno in 2:nframes
        read!(inputvid, img_raw)
        convert_featherscope_img!(view(imgs, :, :, fno), img_raw)
    end
    imgs
    return imgs
end

function _frame_sum_intensity(img_raw, roi_xr, roi_yr)
    accum = UInt64(0)
    @inbounds for yi in eachindex(roi_yr)
        for xi in eachindex(roi_xr)
            intensity = convert_featherscope_rgb(img_raw[roi_xr[xi], roi_yr[yi]])
            accum += intensity
        end
    end
    accum
end

function frame_sum_intensity(img_raw, roi_xr, roi_yr, nt = nthreads())
    if nt > 1
        ny = length(roi_yr)
        blksize = cld(ny, nt)
        tasks = Vector{Task}(undef, nt)
        @inbounds for tno in 1:nt
            lo = (tno - 1) * blksize + first(roi_yr)
            hi = min(first(roi_yr) + tno * blksize - 1, last(roi_yr))
            tasks[tno] = @spawn _frame_sum_intensity(img_raw, roi_xr, lo:hi)
        end
        accum = UInt64(0)
        @inbounds for tno in 1:nt
            accum += fetch(tasks[tno])::UInt64
        end
    else
        accum = _frame_sum_intensity(img_raw, roi_xr, roi_yr)
    end
    accum
end

frame_avg_intensity(img_raw, roi_xr, roi_yr, norm, nt = nthreads()) =
    norm * frame_sum_intensity(img_raw, roi_xr, roi_yr, nt)

function determine_if_frame_exposed(img_raw, roi_xr, roi_yr, norm, thr, nt = nthreads())
    frame_intensity = frame_avg_intensity(img_raw, roi_xr, roi_yr, norm, nt)
    frame_intensity >= thr
end

function _maxval_min_max_frames(roi_min, roi_max, ib, ie)
    subtr_mv = typemin(eltype(roi_min))
    @inbounds @simd ivdep for i in ib:ie
        subtr_mv = max(roi_max[i] - roi_min[i], subtr_mv)
    end
    subtr_mv
end

function maxval_min_max_frames(roi_min::AbstractArray{T}, roi_max, nt = nthreads()) where T
    nel = length(roi_min)
    if nt > 1
        blksize = cld(nel, nt)
        tasks = Vector{Task}(undef, nt)
        for tno in 1:nt
            lo = (tno - 1) * blksize + 1
            hi = min(tno * blksize, nel)
            @inbounds tasks[tno] = @spawn _maxval_min_max_frames(roi_min,
                                                                 roi_max, lo, hi)
        end
        subtr_mv = typemin(T)
        for tno in 1:nt
            this_mv = fetch(tasks[tno])::T
            subtr_mv = max(this_mv, subtr_mv)
        end
    else
        subtr_mv = _maxval_min_max_frames(roi_min, roi_max, 1, nel)
    end
    subtr_mv
end

function finish_exposure!(min_frames, subtracted_maxvals, exposed_ranges,
                          roi_max, roi_min, exposure_start, exposure_stop, nt)
    subtr_mv = maxval_min_max_frames(roi_min, roi_max, nt)
    push!(min_frames, copy(roi_min))
    push!(subtracted_maxvals, subtr_mv)
    push!(exposed_ranges, exposure_start:exposure_stop)
end

function _add_to_min_max_frames!(roi_max, roi_min, img_raw, roi_xr, roi_yr, yb,
                                 ye)
    @inbounds for yi in yb:ye
        @simd ivdep for xi in eachindex(roi_xr)
            intensity = reinterpret(N6f10,
                                    convert_featherscope_rgb(img_raw[roi_xr[xi],
                                                                     roi_yr[yi]]))
            roi_max[xi, yi] = max(intensity, roi_max[xi, yi])
            roi_min[xi, yi] = min(intensity, roi_min[xi, yi])
        end
    end
end

function add_to_min_max_frames!(roi_max, roi_min, img_raw, roi_xr, roi_yr, nt)
    ny = length(roi_yr)
    if nt > 1
        blksize = cld(ny, nt)
        tasks = Vector{Task}(undef, nt)
        @inbounds for tno in 1:nt
            lo = (tno - 1) * blksize + 1
            hi = min(tno * blksize, ny)
            tasks[tno] = @spawn _add_to_min_max_frames!(roi_max, roi_min,
                                                        img_raw, roi_xr,
                                                        roi_yr, lo, hi)
        end
        foreach(wait, tasks)
    else
        _add_to_min_max_frames!(roi_max, roi_min, img_raw, roi_xr, roi_yr, 1,
                                 ny)
    end
end

function exposure_incr!(roi_max, roi_min, min_frames, subtracted_maxvals,
                        exposed_ranges, exposure_start, img_raw,
                        in_exposure, fno, roi_xr, roi_yr, nt)
    if exposure_start > 0 # in exposed period
        if in_exposure # continue exposure
            add_to_min_max_frames!(roi_max, roi_min, img_raw, roi_xr, roi_yr, nt)
        else # end exposure
            finish_exposure!(min_frames, subtracted_maxvals, exposed_ranges,
                             roi_max, roi_min, exposure_start, fno - 1, nt)
            exposure_start = 0
        end
    else # not in exposure period
        if in_exposure # start exposure
            fill!(roi_max, typemin(N6f10))
            fill!(roi_min, typemax(N6f10))
            add_to_min_max_frames!(roi_max, roi_min, img_raw, roi_xr, roi_yr, nt)
            exposure_start = fno
        end # do nothing if still not exposed
    end
    exposure_start
end

function check_slices(img, roi_x, roi_y)
    checkbounds(img, roi_x, roi_y)
    to_indices(img, (roi_x, roi_y))
end

function feather_video_min_frame_planning(input_fname, thr, roi_x = :,
                                          roi_y = :; shutter_delay = 1,
                                          nt = nthreads())
    outs = frame_iter_preamble(input_fname, roi_x, roi_y)
    outs === nothing && return
    inputvid, img_raw, roi_xr, roi_yr = outs
    norm = get_norm(roi_xr, roi_yr)
    roi_max = Matrix{N6f10}(undef, length(roi_xr), length(roi_yr))
    roi_min = similar(roi_max)

    min_frames = Vector{typeof(roi_min)}()
    subtracted_maxvals = Vector{N6f10}()
    exposed_ranges = Vector{UnitRange{Int}}()

    fno = 1
    exposure_start = 0
    is_exposed = determine_if_frame_exposed(img_raw, roi_xr, roi_yr,
                                            norm, thr, nt)
    nexposed = ifelse(is_exposed, 1, 0)
    in_exposure = nexposed > shutter_delay
    exposure_start = exposure_incr!(roi_max, roi_min, min_frames,
                                    subtracted_maxvals, exposed_ranges,
                                    exposure_start, img_raw,
                                    in_exposure, fno, roi_xr,
                                    roi_yr, nt)
    while !eof(inputvid)
        read!(inputvid, img_raw)
        fno += 1
        is_exposed = determine_if_frame_exposed(img_raw, roi_xr, roi_yr,
                                                norm, thr, nt)
        nexposed = ifelse(is_exposed, nexposed + 1, 0)
        in_exposure = nexposed > shutter_delay
        exposure_start = exposure_incr!(roi_max, roi_min, min_frames,
                                        subtracted_maxvals,
                                        exposed_ranges, exposure_start,
                                        img_raw, in_exposure, fno,
                                        roi_xr, roi_yr, nt)
    end
    if exposure_start > 0 # last frame was exposed, finish exposure
        finish_exposure!(min_frames, subtracted_maxvals, exposed_ranges,
                         roi_max, roi_min, exposure_start, fno, nt)
    end
    return min_frames, subtracted_maxvals, exposed_ranges, fno
end

function streaming_intensities(fname, roi_x = :, roi_y = :; nt = nthreads())
        outs = frame_iter_preamble(fname, roi_x, roi_y)
    outs === nothing && return Float64[]
    r, img_raw, roi_xr, roi_yr = outs
    norm = get_norm(roi_xr, roi_yr)

    nframes = get_number_frames(fname)
    if nframes === nothing
        error("Could not find the number of frames from video container $fname")
    end

    intensities = Vector{Float64}(undef, nframes)
    fno = 1
    @inbounds intensities[fno] = frame_avg_intensity(img_raw, roi_xr, roi_yr,
                                                   norm, nt)
    while !eof(r) && fno < nframes
        read!(r, img_raw)
        fno += 1
        @inbounds intensities[fno] = frame_avg_intensity(img_raw, roi_xr,
                                                         roi_yr, norm, nt)
    end
    fno < nframes && resize!(intensities, fno)
    return intensities
end

function update_exposure_first_frame(ignore_exposure, intensity, thr)
    above_thr = intensity >= thr
    # if intensity falls below thr, ignore_exposure should stay false
    ignore_exposure &= above_thr
    is_exposed = !ignore_exposure & above_thr
    ignore_exposure, is_exposed
end

"""
    find_first_exposed_frame(fname, thr, roi_x = :, roi_y = : ;
                             nt = nthreads(), shutter_delay = 1,
                             skip_exposure_at_start = true) -> Union{Int, Nothing}

Find the average intensity in the roi of successive frames of `fname`, and
return the frame number where the intensity is greater than or equal to `thr`.
If `fname` is empty, or if all frames have an average intensity in the roi less
than `thr`, then return `nothing`.
"""
function find_first_exposed_frame(fname, thr, roi_x = :, roi_y = : ;
                                  nt = nthreads(), shutter_delay = 1,
                                  skip_exposure_at_start = true)
    outs = frame_iter_preamble(fname, roi_x, roi_y)
    outs === nothing && return nothing
    r, img_raw, roi_xr, roi_yr = outs
    norm = get_norm(roi_xr, roi_yr)

    fno = 1
    intensity = frame_avg_intensity(img_raw, roi_xr, roi_yr, norm, nt)
    ignore_exposure, is_exposed = update_exposure_first_frame(skip_exposure_at_start,
                                                              intensity, thr)
    nexposed = ifelse(is_exposed, 1, 0)
    while !eof(r) & (nexposed <= shutter_delay)
        fno += 1
        read!(r, img_raw)
        intensity = frame_avg_intensity(img_raw, roi_xr, roi_yr, norm, nt)
        ignore_exposure, is_exposed = update_exposure_first_frame(ignore_exposure,
                                                                  intensity, thr)
        nexposed = ifelse(is_exposed, nexposed + 1, 0)
    end
    return eof(r) ? nothing : fno
end

function find_exposed_frame_ranges(fname, thr, roi_x = :, roi_y = : ;
                                   nt = nthreads(), shutter_delay = 1,
                                   skip_exposure_at_start = true)
    out = Vector{UnitRange{Int}}()
    frame_info = frame_iter_preamble(fname, roi_x, roi_y)
    frame_info === nothing && return out
    r, img_raw, roi_xr, roi_yr = frame_info
    norm = get_norm(roi_xr, roi_yr)

    fno = 1
    intensity = frame_avg_intensity(img_raw, roi_xr, roi_yr, norm, nt)
    ignore_exposure, is_exposed = update_exposure_first_frame(skip_exposure_at_start,
                                                              intensity, thr)
    nexposed = ifelse(is_exposed, 1, 0)
    while !eof(r)
        fno += 1
        read!(r, img_raw)
        intensity = frame_avg_intensity(img_raw, roi_xr, roi_yr, norm, nt)
        ignore_exposure, is_exposed = update_exposure_first_frame(ignore_exposure,
                                                                  intensity, thr)
        if !is_exposed & (nexposed > shutter_delay) # Leaving exposure
            last_exposed = fno - 1
            push!(out, last_exposed - nexposed + shutter_delay + 1:
                  last_exposed - shutter_delay)
        end
        nexposed = ifelse(is_exposed, nexposed + 1, 0)
    end
    if nexposed > shutter_delay # Unfinished exposure
        # Do not account for the delay in the shutter closing at the end of file
        push!(out, fno - nexposed + shutter_delay + 1: fno)
    end
    out
end
