const FEATHER_SYNC_HIGH = 3.3
const FEATHER_SHUTTER_HIGH = 5.0

mmap_alloc(io, ::Type{T}, nrow, ncol) where T<: Matrix = mmap(io, T, (nrow, ncol))
mmap_alloc(io, ::Type{T}, nrow, ncol) where T<:Vector = mmap(io, T, (ncol,))

function estimate_nel(::Type{T}, fname) where T
    nbytes = filesize(fname)
    nel = div(nbytes, sizeof(T))
end

estimate_ncol(::Type{T}, fname, nrow::Integer = 1) where T =
    div(estimate_nel(T, fname), nrow)

estimate_sync_ncol(fname) = estimate_ncol(Float64, fname, 3)

function __mmap_binary(::Type{T}, fname, nrow::Integer = 1) where T <: Array
    ncol = estimate_ncol(eltype(T), fname, nrow)
    open(fname, "r") do io
        arr = mmap_alloc(io, T, nrow, ncol)
        arr
    end
end

_mmap_binary(::Type{T}, fname, nrow) where T<:Matrix =
    __mmap_binary(T, fname, nrow)

function _mmap_binary(::Type{T}, fname, nrow) where T <: Vector
    nrow == 1 || throw(ArgumentError("nrow must be one for vectors"))
    __mmap_binary(T, fname, nrow)
end

function mmap_binary(::Type{T}, fname, nrow) where T <: Array
    nrow > 0 || throw(ArgumentError("nrow must be positive"))
    !isfile(fname) && throw(ArgumentError("File $fname does not exist"))
    _mmap_binary(T, fname, nrow)
end

open_audio_sync(fname) = mmap_binary(Matrix{Float64}, fname, 3)

function open_utinstants(fname, ver = v"2")
    if ver == v"1"
        ts_raw = mmap_binary(Vector{Float64}, fname, 1)
        ts = convert.(Int64, ts_raw)
    elseif ver == v"2"
        ts = mmap_binary(Vector{Int64}, fname, 1)
    else
        throw(ArgumentError("Unknown version $ver"))
    end
    ts
end

function find_sync_edges(sync_pulses::AbstractVector{<:Number},
                         sync_high::Number = FEATHER_SYNC_HIGH,)
    find_all_edge_triggers(sync_pulses, sync_high / 2)
end

find_sync_edges(sync_data::AbstractMatrix, args...) =
    find_sync_edges(view(sync_data, 2, :), args...)

function find_shutter_edges(shutter_signal::AbstractVector{<:Number},
                               shutter_high = FEATHER_SHUTTER_HIGH)
    find_all_edge_triggers(shutter_signal, shutter_high / 2)
end

find_shutter_edges(sync_data::AbstractMatrix, args...) =
    find_shutter_edges(view(sync_data, 3, :), args...)

"""
    measure_framerate(sync_edge_ndxs::Vector{Int}, fs_sync::Float64[,
                      framerate_precision:Rational]) -> Float64, Rational{Int}

Determine the framerate of a video from the indices of its sync pulses,
`sync_edge_ndxs`, and the sampling rate, `fs_sync`. If `framerate_precision` is
not specified, then the framerate will be a `Float64`, otherwise it will be
rounded to the nearest multiple of `framerate_precision`, and returned as a
`Rational{Int}`.
"""
measure_framerate(sync_edge_ndxs::AbstractVector{<:Number}, fs_sync::Number) =
    fs_sync / mean(diff(sync_edge_ndxs))

function measure_framerate(sync_edge_ndxs, fs_sync, framerate_precision::Rational)
    framerate_f = measure_framerate(sync_edge_ndxs, fs_sync)
    framerate_num = round(Int, denominator(framerate_precision) * framerate_f)
    framerate = framerate_num // denominator(framerate_precision)
    return framerate
end
