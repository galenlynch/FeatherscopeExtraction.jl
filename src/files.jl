const FEATHER_VIDEO_REG = r"videoOut_(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})T(?<hours>\d{2})_(?<minutes>\d{2})_(?<seconds>\d{2}).avi"

const FEATHER_SYNC_REG = r"audioOut_(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})T(?<hours>\d{2})_(?<minutes>\d{2})_(?<seconds>\d{2})(?:\.(?<fractional>\d+)-04_00)?"

const FEATHER_TS_REG = r"timestampsOut_(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})T(?<hours>\d{2})_(?<minutes>\d{2})_(?<seconds>\d{2})(?:\.(?<fractional>\d+)-04_00)?"

function sync_searchreg(m::RegexMatch)
    Regex("audioOut_$(m[1])-$(m[2])-$(m[3])T$(m[4])_$(m[5])_$(m[6])")
end

function vid_datetime(m::RegexMatch)
    timeparts = ntuple(i -> parse(Int, m.captures[i]), Val(6))
    DateTime(timeparts...)
end

function sync_ts_datetime(m::RegexMatch)
    timeparts = ntuple(i -> parse(Int, m.captures[i]), Val(6))
    if m[:fractional] === nothing
        millis = 0
    else
        frac_sec = parse(Float32, "0." * m[:fractional])
        millis = round(Int, frac_sec * 1000)
    end
    DateTime(timeparts..., millis)
end
