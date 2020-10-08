module FeatherscopeExtraction

using ColorTypes: RGB, blue, green
import VideoIO
using VideoIO: openvideo, VideoReader, get_number_frames, prepareencoder,
    appendencode!, finishencode!, mux
import FFMPEG
using FixedPointNumbers: Normed, N6f10
using Mmap: mmap
using Dates: DateTime, Second, Millisecond
using Statistics: mean, median

import Base.Threads: @spawn, nthreads

using GLUtilities: ndx_to_t, find_all_edge_triggers

export convert_feather_video_frames,
    convert_featherscope_img,
    convert_featherscope_img!,
    determine_featherscope_filetype,
    open_audio_sync,
    open_utinstants,
    feather_video_min_frame_planning,
    file_triplets,
    find_exposed_frame_ranges,
    find_first_exposed_frame,
    framedimensions,
    group_featherfiles,
    measure_framerate,
    streaming_intensities,
    sync_searchreg,
    sync_triplets,
    triplet_sync_info,
    video_sync_alignment

include("files.jl")
include("videos.jl")
include("binary_files.jl")
include("sync.jl")

end # module
