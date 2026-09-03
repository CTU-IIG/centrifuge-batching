function run_centrifuge!(sim::Simulation, stat::SystemState)

  function reset_centrifuge(event, stat::SystemState, sim::Simulation)
    append!(stat.done, stat.in_centrifuge)
    deleteall!(stat.in_centrifuge)
  end
  batch_contents = isempty(stat.in_centrifuge) ? Int64[] : Int64.(stat.in_centrifuge)
  batch_time = round(Int64, now(sim))
  push!(stat.batches, (batch_time, batch_contents))

  event = timeout(sim, stat.centrifuging_time)
  @callback reset_centrifuge(event, stat, sim)
  stat.centrifuge_event = event
end


@resumable function sample_dispatcher_process(
  sim::Simulation, stat::SystemState,
  policy::Process
)
  events = vcat(
    [(time=s.time_requested, sid=s.id, type=:registered) for s ∈ stat.samples],
    [(time=s.time_arrived, sid=s.id, type=:arrived) for s ∈ stat.samples]
  )
  events = @pipe(events
    |> DataFrame
    |> groupby(_, :time)
    |> collect(_) 
    |> (x -> x .|> (y -> y |> eachrow .|> NamedTuple))
    |> sort(_, by=x->x[1].time)
  )
  
  for event ∈ events
    @yield timeout(sim, max(0, event[1].time - now(sim)))
    for subevent ∈ event
      if subevent.type == :registered
        push!(stat.in_transit, subevent.sid)
      else  # :arrived
        delete!(stat.in_transit, subevent.sid)
        push!(stat.available, subevent.sid)
      end
    end
    interrupt(policy)
  end
end


@resumable function lab_process(
  sim::Simulation, stat::SystemState, simend::ConcurrentSim.Timeout,
  policy::Function, policy_state::Union{Dict,Nothing}=nothing
)
  while length(stat.done) != length(stat.samples) && state(simend) != ConcurrentSim.processed
    (decision, policy_state) = policy(sim, stat, policy_state)
    interrupts = Vector{AbstractEvent}()
    for d ∈ decision
      if d === nothing || state(d) == ConcurrentSim.processed
        continue
      end
      push!(interrupts, d)
    end
    push!(interrupts, simend)
    try
      @yield AnyOf(interrupts...)
    catch
    end
  end
end


function run_simulation(
  instance::Instance, policy; 
  policy_state=nothing, time_horizon=Hour(32)
)
  sim = Simulation()
  simend = timeout(sim, Second(time_horizon).value)
  stat = SystemState(instance, sim)
  lproc = @process lab_process(sim, stat, simend, policy, policy_state)
  @process sample_dispatcher_process(sim, stat, lproc)
  run(sim, simend)
  return stat
end
