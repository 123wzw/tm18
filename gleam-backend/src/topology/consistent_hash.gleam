import gleam/list
import gleam/map
import gleam/int
import gleam/string
import gleam/option.{type Option, Some, None}
import gleam/io

pub opaque type ConsistentHash {
  ConsistentHash(
    ring: List(#(Int, String)),
    shards: Map(String, Subject(actor_types.ActorMessage)),
    virtual_nodes: Int,
  )
}

pub fn new(virtual_nodes: Int) -> ConsistentHash {
  ConsistentHash(
    ring: [],
    shards: map.new(),
    virtual_nodes: virtual_nodes,
  )
}

pub fn add_shard(
  hash: ConsistentHash,
  shard_name: String,
  shard_subject: Subject(actor_types.ActorMessage),
) -> ConsistentHash {
  let new_ring_points = list.map(
    list.range(0, hash.virtual_nodes - 1),
    fn(i) {
      let key = shard_name <> ":" <> int.to_string(i)
      #(hash_key(key), shard_name)
    },
  )

  let new_ring = merge_sorted(hash.ring, new_ring_points)
  let new_shards = map.put(hash.shards, shard_name, shard_subject)

  ConsistentHash(
    ring: new_ring,
    shards: new_shards,
    virtual_nodes: hash.virtual_nodes,
  )
}

pub fn remove_shard(
  hash: ConsistentHash,
  shard_name: String,
) -> ConsistentHash {
  let new_ring = list.filter(hash.ring, fn(_hash_val, name) {
    name != shard_name
  })
  let new_shards = map.delete(hash.shards, shard_name)

  ConsistentHash(
    ring: new_ring,
    shards: new_shards,
    virtual_nodes: hash.virtual_nodes,
  )
}

pub fn get_shard(
  hash: ConsistentHash,
  device_id: String,
) -> Option(Subject(actor_types.ActorMessage)) {
  case hash.ring {
    [] -> None
    _ -> {
      let target = hash_key(device_id)
      case find_shard(hash.ring, target) {
        Some(shard_name) -> map.get(hash.shards, shard_name) |> result.ok
        None ->
          case list.first(hash.ring) {
            Ok(#(_, first_name)) -> map.get(hash.shards, first_name) |> result.ok
            Error(_) -> None
          }
      }
    }
  }
}

pub fn get_shard_name(
  hash: ConsistentHash,
  device_id: String,
) -> Option(String) {
  case hash.ring {
    [] -> None
    _ -> {
      let target = hash_key(device_id)
      case find_shard(hash.ring, target) {
        Some(shard_name) -> Some(shard_name)
        None ->
          case list.first(hash.ring) {
            Ok(#(_, first_name)) -> Some(first_name)
            Error(_) -> None
          }
      }
    }
  }
}

pub fn shard_count(hash: ConsistentHash) -> Int {
  map.size(hash.shards)
}

pub fn get_all_shard_names(hash: ConsistentHash) -> List(String) {
  map.keys(hash.shards)
}

fn find_shard(ring: List(#(Int, String)), target: Int) -> Option(String) {
  case ring {
    [] -> None
    [#(hash_val, name), ..rest] -> {
      case hash_val >= target {
        True -> Some(name)
        False -> find_shard(rest, target)
      }
    }
  }
}

fn hash_key(key: String) -> Int {
  let hash = erlang.phash2(key, 1_000_000_000)
  hash
}

fn merge_sorted(
  left: List(#(Int, String)),
  right: List(#(Int, String)),
) -> List(#(Int, String)) {
  case left, right {
    [], right -> right
    left, [] -> left
    [#(lh, ln), ..lrest], [#(rh, rn), ..rrest] -> {
      case lh <= rh {
        True -> [#(lh, ln), ..merge_sorted(lrest, right)]
        False -> [#(rh, rn), ..merge_sorted(left, rrest)]
      }
    }
  }
}

pub fn describe(hash: ConsistentHash) -> Nil {
  io.println("Consistent Hash Ring:")
  io.println("  Virtual nodes per shard: " <> int.to_string(hash.virtual_nodes))
  io.println("  Total shards: " <> int.to_string(shard_count(hash)))
  list.each(hash.ring, fn(hash_val, name) {
    io.println("  [" <> int.to_string(hash_val) <> "] -> " <> name)
  })
}

import gleam/erlang/process.{type Subject}
import gleam/result
import actor/types as actor_types
