"""
    load_days(path)

Load the numbered `.jls` daily-instance files from `path` in numerical order.
"""
function load_days(path::AbstractString)::Vector{DailySamples}
  files = filter(name -> endswith(name, ".jls"), readdir(path))
  file_id(name) = parse(Int, splitext(name)[1])
  sort!(files; by=file_id)
  return [Serialization.deserialize(joinpath(path, file)) for file in files]
end

"""
    load_transport_bounds(path)

Load anonymized per-department vital transport-time bounds. Values are returned
as integer ranges in seconds, which provide the `minimum` and `maximum`
interface expected by the stochastic policies.
"""
function load_transport_bounds(path::AbstractString)::Dict{String,UnitRange{Int}}
  lines = readlines(path)
  bounds = Dict{String,UnitRange{Int}}()
  for line in Iterators.drop(lines, 1)
    isempty(strip(line)) && continue
    fields = strip.(split(line, ','))
    department = fields[1]
    lower = parse(Int, fields[2])
    upper = parse(Int, fields[3])
    bounds[department] = lower:upper
  end
  return bounds
end

"""
    load_data(path)

Load the released instances and their companion vital transport-time bounds
from a supplementary `data` directory.
"""
function load_data(path::AbstractString)
  days = load_days(joinpath(path, "instances"))
  bounds = load_transport_bounds(joinpath(path, "vital_transport_bounds.csv"))
  return (
    days=days,
    instances=Instance.(days),
    vital_transport_bounds=bounds,
  )
end
