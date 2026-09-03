@enum SamplePriority routine=0 statim=1 vital=2

struct Sample
  id::Int              # starts from 1
  time_requested::Int  # seconds since midnight of the selected day 
  time_arrived::Int    # seconds since midnight of the selected day 
  department::String
  duration::Int        # the maximum of test durations
  priority::SamplePriority
  function Sample(
      id::Int, 
      time_requested::Int, 
      transport_duration::Int, 
      department::String, 
      duration::Int, 
      priority::SamplePriority
    )
    new(id, time_requested, time_requested + transport_duration,
      department, duration, priority)
  end
  function Sample(
      id::Int, 
      time_requested::DateTime, 
      transport_duration::Period, 
      department::String, 
      duration::Period, 
      priority::SamplePriority
    )
    time_requested = (Time(time_requested) - Time(0)) |> Dates.Second |> Dates.value
    transport_duration = transport_duration |> Dates.Second |> Dates.value
    duration = duration |> Dates.Second |> Dates.value
    new(id, time_requested, time_requested + transport_duration,
      department, duration, priority) 
  end
end

Base.show(io::IO, s::Sample) =
  print(io, "Sample(id=$(s.id), req=$(s.time_requested), " *
            "arr=$(s.time_arrived), dur=$(s.duration))")
