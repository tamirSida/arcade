import Foundation

/// Simple attract-mode player: breadth-first search to the nearest dot (or a nearby frightened
/// chaser), treating tiles close to dangerous chasers as blocked.
public enum AutoPilot {
    public static func choose(sim: WispSim) -> Dir? {
        let start = sim.player.tile
        guard start.x >= 0 && start.x < Maze.width else { return nil } // in the tunnel: keep going
        let maze = sim.maze

        var danger = Set<TilePos>()
        var prey = Set<TilePos>()
        for c in sim.chasers where c.state == .active {
            let t = c.m.tile
            if c.frightened && sim.frightTicks > 90 {
                prey.insert(t)
            } else if !c.frightened {
                for dy in -2...2 { for dx in -2...2 where abs(dx) + abs(dy) <= 2 { danger.insert(TilePos(t.x + dx, t.y + dy)) } }
            }
        }
        danger.remove(start)

        func wrapX(_ p: TilePos) -> TilePos {
            var q = p
            if q.x < 0 { q.x = Maze.width - 1 }
            if q.x >= Maze.width { q.x = 0 }
            return q
        }

        var firstStep: [TilePos: Dir] = [:]
        var queue: [TilePos] = [start]
        var head = 0
        firstStep[start] = sim.player.dir
        while head < queue.count && head < 900 {
            let cur = queue[head]; head += 1
            if cur != start {
                let t = maze.tile(cur)
                if t == .dot || t == .energizer || prey.contains(cur) { return firstStep[cur] }
            }
            for d in Dir.allCases {
                let n = wrapX(cur.moved(d))
                guard firstStep[n] == nil, maze.isWalkable(n), !danger.contains(n) else { continue }
                firstStep[n] = cur == start ? d : firstStep[cur]
                queue.append(n)
            }
        }
        // Boxed in: move away from the nearest chaser.
        var best: Dir? = nil
        var bestScore = Int.min
        for d in Dir.allCases where maze.isWalkable(start.moved(d)) {
            let n = start.moved(d)
            let s = sim.chasers.filter { $0.state == .active && !$0.frightened }.map { $0.m.tile.dist2(n) }.min() ?? 0
            if s > bestScore { bestScore = s; best = d }
        }
        return best
    }
}
