module FeatherscopeExtraction

using ColorTypes: RGB, blue, green
import VideoIO
using VideoIO: openvideo, VideoReader
import FFMPEG
using FixedPointNumbers: Normed, N6f10
using Mmap: mmap
using Dates: DateTime, Second, Millisecond

import Base.Threads: @spawn, nthreads

export convert_feather_video_frames,
    convert_featherscope_img,
    convert_featherscope_img!,
    open_audio_sync,
    open_utinstants,
    feather_video_min_frame_planning,
    file_triplets,
    streaming_intensities,
    sync_searchreg

include("files.jl")
include("videos.jl")
include("binary_files.jl")

end # module
