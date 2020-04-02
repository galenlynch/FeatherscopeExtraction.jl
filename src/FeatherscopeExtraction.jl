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

end # module
