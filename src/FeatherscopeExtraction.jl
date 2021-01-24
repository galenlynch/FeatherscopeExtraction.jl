module FeatherscopeExtraction

using ColorTypes: RGB, blue, green
import VideoIO
using VideoIO: openvideo, VideoReader, get_number_frames, prepareencoder,
    appendencode!, finishencode!, mux
import FFMPEG
using FixedPointNumbers: Normed, N6f10
using Mmap: mmap
using Dates: DateTime, Second, Millisecond

export convert_feather_video_frames,
    convert_featherscope_img,
    convert_featherscope_img!,
    determine_featherscope_filetype,
    open_audio_sync,
    open_utinstants,
    framedimensions,
    group_featherfiles,
    sync_searchreg

include("files.jl")
include("videos.jl")
include("binary_files.jl")
include("sync.jl")

end # module
