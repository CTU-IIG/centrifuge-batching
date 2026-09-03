mutable struct SystemState
  # Instance
  samples::Vector{Sample}
  centrifuging_time::Int
  centrifuge_capacity::Int

  # System state
  in_transit::IndexList
  available::IndexList
  in_centrifuge::IndexList
  done::IndexList

  # Batch log used to derive results
  batches::LinkedList{Tuple{Int64,Vector{Int64}}}

  # Additional simulation state
  buffer_trace::LinkedList{Tuple{Float64,Int64}}
  done_time::Vector{Int}
  centrifuge_event
  tube_to_centrifuge_timestamp::Float64
  

  function SystemState(
    instance::Instance,
    sim::Simulation
  )
    event = Event(sim)
    event.bev.state = ConcurrentSim.idle
    samples = instance.samples.samples
    sample_count = length(samples)
    sort!(samples, by=x -> x.id)
    for (idx, sample) ∈ enumerate(samples)
      if idx != sample.id
        @warn "Sample identifiers must be consecutive and start at 1."
        break
      end
    end
    new(
      samples,
      instance.centrifuging_time,
      instance.centrifuge_capacity,
      IndexList(sample_count),
      IndexList(sample_count),
      IndexList(sample_count),
      IndexList(sample_count),
      LinkedList{Tuple{Int64,Vector{Int64}}}(),
      LinkedList{Tuple{Float64,Int64}}(),
      fill(-1, sample_count),
      event,
      -1.0
    )
  end
end

function Base.show(io::IO, s::SystemState)
  print(io, "Transit: $(s.in_transit), " *
            "Available: $(s.available), " *
            "Centrifuge: $(s.in_centrifuge), " *
            "Done: $(s.done)" * "\n")
  print(io, "Batches done:\n")
  if length(s.batches) == 0
    print(io, "  None\n")
  else
    print(io, "Timestamp, Contents\n")
    for (timestamp, batch) ∈ s.batches
      print(io, "  $(timestamp): $(batch)\n")
    end
  end
end
