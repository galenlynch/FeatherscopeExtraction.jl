module FeatherscopeExtraction

using ColorTypes: RGB, blue, green
import VideoIO
using VideoIO: openvideo, get_number_frames, open_video_out,
    close_video_out!
import FFMPEG
using FixedPointNumbers: Normed, N6f10
using Mmap: mmap
using Dates: DateTime, Second, Millisecond

export convert_feather_video_frames,
    convert_featherscope_img,
    convert_featherscope_img!,
    determine_featherscope_filetype,
    file_triplets,
    open_audio_sync,
    open_utinstants,
    group_featherfiles,
    sync_searchreg,
    sync_ts_datetime

include("files.jl")
include("videos.jl")
include("binary_files.jl")

end # module
