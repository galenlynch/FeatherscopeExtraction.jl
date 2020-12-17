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

function convert_featherscope_img!(outimg::AbstractArray{UInt16}, inimg)
    size(outimg) == size(inimg) || throw(ArgumentError("Sizes are not the same"))
    @inbounds @simd ivdep for i in eachindex(inimg)
        outimg[i] = convert_featherscope_rgb(inimg[i])
    end
    outimg
end

function convert_featherscope_img!(outimg::AbstractArray{N6f10}, inimg)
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

    outs = frame_iter_preamble(input_fname)
    outs === nothing && return false
    inputvid, img_raw = outs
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

function frame_iter_preamble(fname)
    r = openvideo(fname)
    eof(r) && return nothing
    framebuf_p = read(r)::PermutedDimsArray{RGB{Normed{UInt8,8}},2,(2, 1),(2, 1),Array{RGB{Normed{UInt8,8}},2}}
    img_raw = parent(framebuf_p)

    return r, img_raw
end

"""
    convert_feather_video_frames(input_fname; scratch_dir = tempdir())

converts a featherscope DIB RGB video into an array of grayscale images. if
`scratch_dir` is not empty and a valid directory, then the images will be
memory-mapped, otherwise they will be in memory.
"""
function convert_feather_video_frames(input_fname; scratch_dir = tempdir())
    outs = frame_iter_preamble(input_fname)
    outs === nothing && return Array{N6f10, 3}()
    inputvid, img_raw = outs
    img_width, img_height = size(img_raw)
    nframes = get_number_frames(input_fname)
    nframes === nothing && error("Cointainer $input_fname does not report number of frames")

    if !isempty(scratch_dir) && isdir(scratch_dir)
        mpath, mio = mktemp(scratch_dir)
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
