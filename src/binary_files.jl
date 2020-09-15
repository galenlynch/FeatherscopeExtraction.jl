const FEATHER_SYNC_HIGH = 3.3
const FEATHER_SHUTTER_HIGH = 5.0

mmap_alloc(io, ::Type{T}, nrow, ncol) where T<: Matrix = mmap(io, T, (nrow, ncol))
mmap_alloc(io, ::Type{T}, nrow, ncol) where T<:Vector = mmap(io, T, (ncol,))

function __mmap_binary(::Type{T}, fname, nrow::Integer = 1) where T <: Array
    nbytes = filesize(fname)
    elsize = sizeof(eltype(T))
    nel = div(nbytes, elsize)
    ncol = div(nel, nrow)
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

function find_shutter_openings(shutter_signal::AbstractVector{<:Number},
                               shutter_high = FEATHER_SHUTTER_HIGH)
    find_all_edge_triggers(shutter_signal, shutter_high / 2)
end

find_shutter_openings(sync_data::AbstractMatrix, args...) =
    find_sync_edges(view(sync_data, 3, :), args...)
