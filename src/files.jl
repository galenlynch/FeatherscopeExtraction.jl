const FEATHER_VIDEO_REG = r"videoOut_(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})T(?<hours>\d{2})_(?<minutes>\d{2})_(?<seconds>\d{2}).avi"

const FEATHER_SYNC_REG = r"audioOut_(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})T(?<hours>\d{2})_(?<minutes>\d{2})_(?<seconds>\d{2})(?:\.(?<fractional>\d+)-04_00)?"

const FEATHER_TS_REG = r"timestampsOut_(?<year>\d{4})-(?<month>\d{2})-(?<day>\d{2})T(?<hours>\d{2})_(?<minutes>\d{2})_(?<seconds>\d{2})(?:\.(?<fractional>\d+)-04_00)?"

function sync_searchreg(m::RegexMatch)
    Regex("audioOut_$(m[1])-$(m[2])-$(m[3])T$(m[4])_$(m[5])_$(m[6])")
end
