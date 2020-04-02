module FeatherscopeExtraction

using ImageCore, ColorTypes, VideoIO, FixedPointNumbers

function convert_featherscope_rgb(x::RGB{Normed{UInt8, 8}})
    tmp = convert(UInt16, reinterpret(blue(x))) >>> 3
    tmp = tmp | (convert(UInt16, reinterpret(green(x))) << 3)
    return reinterpret(N6f10, tmp)
end

function convert_featherscope_img!(outimg, inimg)
    outimg .= convert_featherscope_rgb.(inimg)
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
    inputvid = VideoIO.openvideo(VideoIO.open(input_fname))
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

function convert_feather_video_frames(input_fname)
    inputio = VideoIO.open(input_fname)
    imgs = try
        inputvid = VideoIO.openvideo(inputio)
        imgs = try
            eof(inputvid) && error("empty video")

            img_raw = VideoIO.read(inputvid)
            img_height, img_width = size(img_raw)

            img_gray = convert_featherscope_img(img_raw)

            nframes = countframes!(img_raw, inputvid, 1)

            imgs = Array{Gray{N6f10}, 3}(undef, img_height, img_width, nframes)
            imgs[:, :, 1] = colorview(Gray, img_gray)
            read!(inputvid, img_raw) # advance past first frame
            for fno in 2:nframes
                read!(inputvid, img_raw)
                convert_featherscope_img!(img_gray, img_raw)
                imgs[:, :, fno] = colorview(Gray, img_gray)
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

end # module
