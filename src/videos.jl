const FEATHER_VIDEO_REG = r"videoOut_(\d{4})-(\d{2})-(\d{2})T(\d{2})_(\d{2})_(\d{2}).avi"

const FEATHER_SYNC_REG = r"audioOut_(\d{4})-(\d{2})-(\d{2})T(\d{2})_(\d{2})_(\d{2})(?:\.(\d+)-04_00)?"

function sync_searchreg(m::RegexMatch)
    Regex("audioOut_$(m[1])-$(m[2])-$(m[3])T$(m[4])_$(m[5])_$(m[6])")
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
                                 output_fname;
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

function countframes!(img_raw, inputvid, offset = 1)
    nframes = offset
    while !eof(inputvid)
        nframes += 1
        read!(inputvid, img_raw)
    end
    seekstart(inputvid)
    return nframes
end

"""
    convert_feather_video_frames(input_fname; parentdir = tempdir())

converts a featherscope DIB RGB video into an array of grayscale images. if
`parentdir` is not empty and a valid directory, then the images will be
memory-mapped, otherwise they will be in memory.
"""
function convert_feather_video_frames(input_fname; parentdir = tempdir())
    inputio = VideoIO.open(input_fname)
    imgs = try
        inputvid = openvideo(inputio)
        imgs = try
            eof(inputvid) && error("empty video")

            img_raw_p = VideoIO.read(inputvid)::PermutedDimsArray{RGB{Normed{UInt8,8}},2,(2, 1),(2, 1),Array{RGB{Normed{UInt8,8}},2}}
            img_raw = parent(img_raw_p)
            img_width, img_height = size(img_raw)

            nframes = countframes!(img_raw, inputvid, 1) # will leave starting frame
            if !isempty(parentdir) && isdir(parentdir)
                mpath, mio = mktemp(parentdir)
                imgs = mmap(mio, Array{N6f10, 3}, (img_width, img_height, nframes))
                close(mio)
                rm(mpath)
            else
                imgs = Array{N6f10, 3}(undef, img_width, img_height, nframes)
            end
            for fno in 1:nframes
                read!(inputvid, img_raw)
                @inbounds convert_featherscope_img!(view(imgs, :, :, fno), img_raw)
            end
            imgs
        finally
            close(inputvid)
        end
    finally
        close(inputio)
    end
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
  inputio = VideoIO.open(input_fname)
    try
        inputvid = openvideo(inputio)
        try
            eof(inputvid) && return

            img_raw_p = VideoIO.read(inputvid)::PermutedDimsArray{RGB{Normed{UInt8,8}},2,(2, 1),(2, 1),Array{RGB{Normed{UInt8,8}},2}}
            img_raw = parent(img_raw_p)

            roi_xr, roi_yr = check_slices(img_raw, roi_x, roi_y)
            nyr = length(roi_yr)
            nxr = length(roi_xr)
            npx = nxr * nyr
            norm = 1/ (npx * reinterpret(N6f10(1)))

            roi_max = Matrix{N6f10}(undef, nxr, nyr)
            roi_min = similar(roi_max)

            min_frames = Vector{typeof(roi_min)}()
            subtracted_maxvals = Vector{N6f10}()
            exposed_ranges = Vector{UnitRange{Int}}()

            fno = 1
            exposure_start = 0
            nexposed = 0
            is_exposed = determine_if_frame_exposed(img_raw, roi_xr, roi_yr,
                                                    norm, thr, nt)
            nexposed = ifelse(is_exposed, nexposed + 1, 0)
            in_exposure = nexposed >= shutter_delay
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
                in_exposure = nexposed >= shutter_delay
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
        finally
            close(inputvid)
        end
    finally
        close(inputio)
    end
end

function streaming_intensities(fname, roi_x = :, roi_y = :; nt = nthreads())
    intensities = Float64[]
    r = openvideo(fname)
    eof(r) && return intensities
    framebuf_p = read(r)::PermutedDimsArray{RGB{Normed{UInt8,8}},2,(2, 1),(2, 1),Array{RGB{Normed{UInt8,8}},2}}
    img_raw = parent(framebuf_p)

    roi_xr, roi_yr = check_slices(img_raw, roi_x, roi_y)
    nxr = length(roi_xr)
    nyr = length(roi_yr)

    npx = nxr * nyr
    norm = 1 / (reinterpret(N6f10(1)) * npx)

    push!(intensities, frame_avg_intensity(img_raw, roi_xr, roi_yr, norm, nt))
    while !eof(r)
        read!(r, img_raw)
        push!(intensities, frame_avg_intensity(img_raw, roi_xr, roi_yr, norm, nt))
    end
    return intensities
end
