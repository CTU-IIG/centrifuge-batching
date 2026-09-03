# Fills centrifuge with samples of a given priority according to a FIFO rule
# Returns the number of vials moved
function fill_centrifuge!(stat::SystemState, priority::SamplePriority)
  available = filter(id->stat.samples[id].priority == priority, collect(stat.available))
  free_centrifuge_slots =  stat.centrifuge_capacity - length(stat.in_centrifuge)

  if isempty(available) || free_centrifuge_slots ≤ 0
    return 0
  end

  vials = @pipe(available 
    |> sort(_, by=id->stat.samples[id].time_arrived) 
    |> first(_, free_centrifuge_slots)
  )

  append!(stat.in_centrifuge, vials)
  delete!(stat.available, vials)
  return length(vials)
end


# Fills centrifuge according to priority, from vital to routine, according to a FIFO rule
# Returns the number of vials moved
function fill_centrifuge!(stat::SystemState)
  total_samples_moved = 0
  for priority ∈ [vital::SamplePriority, statim::SamplePriority, routine::SamplePriority]
    total_samples_moved += fill_centrifuge!(stat, priority)
  end
  return total_samples_moved
end


# Moves vials from centrifuge to available
function clear_centrifuge!(stat::SystemState)
  append!(stat.available, stat.in_centrifuge)
  deleteall!(stat.in_centrifuge)
end


# Clears centrifuge and fills it with samples; returns the number of vials moved
function refill_centrifuge!(stat::SystemState)
  before = length(stat.in_centrifuge)
  clear_centrifuge!(stat)
  fill_centrifuge!(stat)
  return length(stat.in_centrifuge) - before
end

