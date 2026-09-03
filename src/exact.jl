"""
    solve_∑patientTAT_milp(instance::Instance; batches_count=nothing)

Minimize total patient turnaround time using a MILP. Return each nonempty batch
as `(batch_start, sample_ids)`.

# Arguments
- `instance`: Problem instance.
- `batches_count`: Number of available batch slots. By default, use
  `min(number_of_samples, ceil(24 hours / centrifuging_time))`.
"""
function solve_∑patientTAT_milp(
    instance::Instance;
    batches_count=nothing
  )
  samples = instance.samples.samples
  C = instance.centrifuge_capacity
  pc = instance.centrifuging_time

  I = [s.id for s∈samples];                                          # Set of job indexes
  if batches_count === nothing
    batches_count = min(length(I), Int64(ceil(24 * 60 * 60 / pc)))
  end
  B = 1:batches_count;                                               # Set of batch indexes
  a = Dict(s.id => s.time_arrived for s∈samples)                     # Time arrived
  r = Dict(s.id => s.time_requested for s∈samples)                   # Time requested
  pv = Dict(s.id => s.duration for s∈samples)                        # Processing time

  🩸 = direct_model(Gurobi.Optimizer(GUROBI_ENV[]))
  set_silent(🩸);
  @variables(🩸, begin
      sᴮ[B] ≥ 0     # Start time of each batch
      sᴵ[I] ≥ 0     # Start time of each job
      y[I, B], Bin  # If job is in batch
  end);
  @constraints(🩸, begin
      [i∈I],          a[i] ≤ sᴵ[i]
      [i∈B[1:end-1]], sᴮ[i] + pc ≤ sᴮ[i+1]
      [b∈B],          sum(y[:, b]) ≤ C
      [i∈I],          sum(y[i, :]) == 1
      [i∈I, b∈B],     y[i, b] => {sᴵ[i] == sᴮ[b]}
  end);
  @objective(🩸, Min, sum([sᴵ[i] + pv[i] - r[i] for i∈I]));
  optimize!(🩸)

  batches_starts = JuMP.value.(sᴮ) .|> round .|> Int64
  assignments = [[i for i∈I if (y[i, b] |> JuMP.value |> round |> Int64) == 1] for b∈B]
  nonempty_batches = filter(x -> !isempty(x[2]),
    [(batches_starts[b], assignments[b]) for b∈B])

  return nonempty_batches
end


function _find_feasible_solution(r, d, p, b)
  n = length(r)
  by_d = sortperm(1:n, by=x->d[x])

  function BS(deadline::Int64, F::Vector{Int64}, set_size::Int64)
    s = deadline
    while set_size > 0
      s -= p
      if s ≤ 0
        return -1
      end
      while @inbounds F[s] == 1
        s -= 1
        if s ≤ 0
          return -1
        end
      end
      set_size -= b
    end
    return s
  end

  function FR(i::Int64, F::Vector{Int64})
    min_sijq = typemax(Int64)
    @inbounds ri_lessoreq_ru = r[i] .≤ r
    for jq ∈ Iterators.reverse(by_d)
      if d[jq] < d[i]
        break
      end
      set_size = 0
      for u ∈ 1:n
        if @inbounds ri_lessoreq_ru[u] & (d[u] ≤ d[jq])
          set_size += 1
        end
      end
      bs = BS(d[jq], F, set_size)
      if bs < min_sijq
        min_sijq = bs
      end
    end
    si = min_sijq
    if si < r[i]
      return -1
    end
    if r[i] ≤ si < r[i] + p
      F[max(si-p+1, 1):r[i]-1] .= 1
    end
    return F
  end

  function FS(F::Vector{Int64})
    q = 1
    B = []
    B_starts = []
    unsheduled = collect(1:n)
    while !isempty(unsheduled)
      t1 = q == 1 ? 0 : B_starts[q-1] + p
      t2 = minimum((r[j] for j ∈ unsheduled))
      t = max(t1, t2)
      while F[t] == 1
        t += 1
      end
      Bq = @pipe(unsheduled
        |> filter(j -> r[j] ≤ t, _)
        |> sort(_, by=j->d[j] * (n+100) + j) # sort by deadline, breaking ties by index
        |> first(_, b)
      )
      filter!(j -> !(j ∈ Bq), unsheduled)
      push!(B_starts, t)
      push!(B, Bq)
      q += 1
    end
    return collect(zip(B_starts, B))
  end

  F = zeros(Int64, maximum(d)+1)
  for i ∈ n:-1:1
    F = FR(i, F)
    if F == -1
      return nothing
    end
  end

  return FS(F)
end

function default_update_d(value, d, r, e, τ, vp, io)
  e[io] .+ τ[io] .+ 15*60 .+ max.(0, value .- (vp[io] + τ[io]))
end

"""
    solve_Lmax(instance::Instance; algvital=nothing, algstatim=nothing,
               algroutine=nothing, postprocess=false,
               update_d=default_update_d)

Optimize maximum lateness sequentially by sample priority, treating each higher
priority as lexicographically more important than all lower priorities. Optional
scheduling functions can fix a priority's schedule before the remaining
priorities are optimized.

# Arguments
- `instance`: Problem instance.
- `algvital`, `algstatim`, `algroutine`: Optional scheduling functions applied
  to the corresponding priority before optimizing the remaining priorities.
- `postprocess`: Whether to tighten deadlines for individual samples after the
  priority stages.
- `update_d`: Function used to update deadlines during binary search.
"""
function solve_Lmax(instance::Instance; 
    algvital=nothing, algstatim=nothing, algroutine=nothing,
    postprocess=false, update_d=default_update_d)
  samples = instance.samples.samples
  samples = sort(samples, by=x->x.time_arrived)

  b = instance.centrifuge_capacity
  bp = instance.centrifuging_time
  vp = [s.duration for s ∈ samples]
  e = [s.time_requested for s ∈ samples]
  r = [s.time_arrived for s ∈ samples]
  d = [s.time_arrived + 24*3600 for s ∈ samples]
  τ = r - e
  priorities = [s.priority for s ∈ samples]

  function apply_algotithm!(algorithm, priority)
    filtered_samples = Instance(
      DailySamples(
        filter(s -> s.priority == priority, samples),
        instance.samples.day,
        instance.samples.id
      ),
      instance.centrifuge_capacity,
      instance.centrifuging_time
    )
    batches = algorithm(filtered_samples)
    sample_centrifuging_starts = Dict(i => b[1] for b ∈ batches for i∈b[2])
    for (idx, s) ∈ enumerate(samples)
      if s.priority == priority
        d[idx] = sample_centrifuging_starts[s.id] + bp
        r[idx] = sample_centrifuging_starts[s.id]
      end
    end
  end

  priorities_to_optimize = []
  if !isnothing(algvital)
    apply_algotithm!(algvital, vital)
  else
    push!(priorities_to_optimize, vital)
  end
  if !isnothing(algstatim)
    apply_algotithm!(algstatim, statim)
  else
    push!(priorities_to_optimize, statim)
  end
  if !isnothing(algroutine)
    apply_algotithm!(algroutine, routine)
  else
    push!(priorities_to_optimize, routine)
  end

  function _optimize_d!(io)  # Indices of samples whose deadlines are optimized.
    isempty(io) && return
    initial_d = copy(d[io])
    lower = 0
    upper = maximum(d[io] - r[io] .+ bp)

    function _update_d!(value)
      d[io] .= update_d(value, d, r, e, τ, vp, io)
      d[io] .= min.(d[io], initial_d)
    end

    while lower != upper
      current = (lower + upper) ÷ 2
      _update_d!(current)
      # Lower-priority samples remain in this feasibility check with their initial
      # 24-hour deadlines; these bounds are nonbinding for the study instances.
      if isnothing(_find_feasible_solution(r, d, bp, b))
        lower = current + 1
      else
        upper = current
      end
    end
    _update_d!(lower)
  end

  for priority ∈ priorities_to_optimize
    which = findall(x->x == priority, priorities)
    _optimize_d!(which)
  end

  if postprocess
    for i ∈ 1:length(samples)
      _optimize_d!([i])
    end
  end
  
  result = _find_feasible_solution(r, d, bp, b)
  return map(x->(x[1], map(y->samples[y].id, x[2])), result)
end
