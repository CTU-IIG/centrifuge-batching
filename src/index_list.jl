mutable struct IndexList
  length::Union{Int}
  list::LinkedList{Int}
  array::Vector{Union{ListNode{Int64},Nothing}}
  IndexList(size) = new(0, LinkedList{Int}(),
    Vector{Union{ListNode{Int64},Nothing}}(fill(nothing, size)))
end

function Base.push!(v::IndexList, e::Int)
  v.array[e] !== nothing && return
  v.array[e] = push!(v.list, e)
  v.length += 1
end

function delete!(v::IndexList, element::Int)
  v.array[element] === nothing && return
  deleteat!(v.list, v.array[element])
  v.array[element] = nothing
  v.length -= 1
end

function delete!(v::IndexList, elements)
  for i ∈ elements
    delete!(v, i)
  end
end

function Base.show(io::IO, container::IndexList)
  print(io, [i for i ∈ container.list])
end

function Base.length(v::IndexList)
  return v.length
end

function Base.iterate(v::IndexList)
  return iterate(v.list)
end

function Base.iterate(v::IndexList, e)
  return iterate(v.list, e)
end

function Base.append!(v::IndexList, items)
  for i ∈ items
    push!(v, i)
  end
end

function deleteall!(v::IndexList)
  for i ∈ v.list
    v.array[i] = nothing
  end
  v.list = LinkedList{Int}()
  v.length = 0
end
