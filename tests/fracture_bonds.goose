import shot from "../src";
import jade_impact from "../studies";
import binary;

fn cuts() {
    var stone = fracture::Block {};
    var bonds: rigid::Bond[>..] = [];
    assert(!fracture::bonds(bonds,stone,1));
    assert(fracture::voronoi(stone,rgb(2),[v(-1,-1,-1),v(1,1,1)]) == "");
    assert(fracture::bonds(bonds,stone,0.77,3));
    assert(bonds.len == 1);
    let b = bonds[0];
    assert(b.a == 3 && b.b == 4 && b.first == 3 && b.strength == 0.77);
    // Regular hexagon through the cube midpoint with side length sqrt(2).
    assert(abs(b.area-5.19615242) < 1e-6);
    assert(length(stone.pieces[0].center+b.local_a.offset) < 1e-6);
    assert(length(stone.pieces[1].center+b.local_b.offset) < 1e-6);
    assert(!fracture::bonds(bonds,stone,0));
    assert(!fracture::bonds(bonds,stone,0.25,-1));
    assert(bonds.len == 1 && bonds[0] == b);
    assert(fracture::voronoi(stone,rgb(1),[float3_0]) == "");
    assert(fracture::bonds(bonds,stone,0.08) && bonds.len == 1);
}

fn brick() -> rigid::Shape { rigid::Shape.Box { rgb(0.5) } }
fn vacuum() -> rigid::Config { rigid::Config { gravity:float3_0,planes:[],hz:120,iterations:48 } }

fn chain() {
    var stone = fracture::Block {};
    let sites = [v(-1.5,0,0),v(-0.5,0,0),v(0.5,0,0),v(1.5,0,0)];
    assert(fracture::voronoi(stone,v(4,1,1),sites) == "");
    var bonds: rigid::Bond[>..] = [];
    assert(fracture::bonds(bonds,stone,0.6));
    assert(bonds.len == 3);
    for b,i in bonds {
        assert(b.a == i && b.b == i+1 && b.area == 1);
        assert(b.local_a.offset == v(0.5,0,0) && b.local_b.offset == v(-0.5,0,0));
    }
    var bodies: rigid::Body[>..] = [];
    for p in stone.pieces { bodies.push(rigid::Body { brick(),p.center }); }
    var cfg = vacuum();
    cfg.impacts.push(rigid::Impact { 0.1,0,v(-0.1,0,0) });
    cfg.impacts.push(rigid::Impact { 0.2,0,v(-1,0,0) });
    cfg.impacts.push(rigid::Impact { 0.4,0,v(2,0,0) });
    var s = rigid::State {};
    var events: rigid::Break[>..] = [];
    assert(rigid::solve(s,bodies[..],cfg,0.15,[],bonds[..]));
    // Initially adjacent boxes touch, yet no internal contact is created.
    assert(s.contacts.len == 0 && s.visible == 0 && s.history.len == 0);
    for i in 4 { assert(abs(rigid::pose(s,i).velocity.x+0.025) < 1e-6); }
    assert(abs(s.loads[0].peak-0.075) < 1e-6);
    assert(rigid::solve(s,bodies[..],cfg,0.207,[],bonds[..]));
    assert(s.history.len == 1 && s.visible == 0 && !rigid::broken(s,0));
    rigid::drain(events,s);
    assert(events.len == 0);
    let when: f32 = 25.0/120;
    assert(rigid::solve(s,bodies[..],cfg,when,[],bonds[..]));
    rigid::drain(events,s);
    assert(events.len == 1 && rigid::broken(s,0) && !rigid::broken(s,1) && !rigid::broken(s,2));
    let event = events[0];
    assert(event.time == when && event.a == 0 && event.b == 1 && event.bond == 0);
    assert(abs(event.position.x+1.006875) < 1e-5);
    // For four equal masses, each interface carries the inertia of the
    // pieces to its right. Only the first reaction exceeds 0.6 N s.
    assert(distance(event.impulse,v(0.75,0,0)) < 1e-5 && event.couple == float3_0);
    assert(event.limit == 0.6 && abs(event.load-0.75) < 1e-5);
    assert(abs(s.loads[1].peak-0.5) < 1e-5 && abs(s.loads[2].peak-0.25) < 1e-5);
    assert(!s.fallback && !rigid::excluded(s,0,1) && rigid::excluded(s,1,2));
    assert(rigid::solve(s,bodies[..],cfg,when,[],bonds[..]));
    rigid::drain(events,s);
    assert(events.len == 0);
    assert(rigid::solve(s,bodies[..],cfg,0.38,[],bonds[..]));
    assert(abs(rigid::pose(s,0).velocity.x+1.025) < 1e-5);
    assert(abs(rigid::pose(s,1).velocity.x+0.025) < 1e-5);
    assert(rigid::solve(s,bodies[..],cfg,0.3,[],bonds[..]));
    rigid::drain(events,s);
    assert(events.len == 0);
    assert(rigid::solve(s,bodies[..],cfg,0.6,[],bonds[..]));
    // Return the loose brick to its original neighbour. Reenabled contact
    // exchanges momentum without breaking either of the surviving faces.
    assert(s.contacts.len > 0 && s.history.len == 1);
    for c in s.contacts { assert(c.a == 0 && c.b == 1); }
    for i in 4 { assert(abs(rigid::pose(s,i).velocity.x-0.225) < 0.00001); }
    let final = rigid::pose(s,0);
    assert(rigid::solve(s,bodies[..],cfg,0.207,[],bonds[..]));
    assert(!rigid::broken(s,0));
    assert(rigid::solve(s,bodies[..],cfg,0.6,[],bonds[..]));
    rigid::drain(events,s);
    assert(events.len == 1 && events[0] == event && rigid::pose(s,0) == final);
    bonds[0].strength = 0.9;
    assert(rigid::solve(s,bodies[..],cfg,0.3,[],bonds[..]) && s.visible == 0);
    assert(abs(rigid::pose(s,0).velocity.x+0.275) < 1e-5);
    let strong = bonds[0];
    assert(!rigid::solve(s,bodies[..],cfg,0,[],[strong,strong]));
    assert(!rigid::solve(s,bodies[..],cfg,0,[rigid::Joint { rigid::Kind.Fixed,0,1 }],[strong]));
    bonds[0].area = 0;
    assert(!rigid::solve(s,bodies[..],cfg,0,[],bonds[..]));
}

fn projectile() {
    var stone = fracture::Block {};
    assert(fracture::voronoi(stone,v(2,1,1),[v(-0.5,0,0),v(0.5,0,0)]) == "");
    var bonds: rigid::Bond[>..] = [];
    assert(fracture::bonds(bonds,stone,0.3,1));
    let bodies = [
        rigid::Body { shape:rigid::Shape.Sphere { 0.2 },position:v(-0.5,-1.5,0),velocity:v(0,4,0),mass:0.6 },
        rigid::Body { shape:brick(),position:v(-0.5,0,0),friction:0 },
        rigid::Body { shape:brick(),position:v(0.5,0,0),friction:0 },
    ];
    var s = rigid::State {};
    // No authored impulses. Contact with the ball supplies the fracture load.
    assert(rigid::solve(s,bodies[..],vacuum(),0.55,[],bonds[..]));
    assert(s.visible == 1);
    let e = s.history[0];
    assert(e.time > 0.19 && e.time < 0.215 && e.a == 0 && e.b == 1 && e.load > e.limit);
    var momentum = float3_0;
    for b,i in bodies { momentum += rigid::pose(s,i).velocity*b.mass; }
    assert(distance(momentum,v(0,2.4,0)) < 1e-5 && rigid::pose(s,1).velocity.y > 1);
}

fn thresholds() {
    // A unit pull on four equal masses loads the first face by 0.75
    // in any orientation. At capacity there must be no release.
    var stone = fracture::Block {};
    let sites = [v(-1.5,0,0),v(-0.5,0,0),v(0.5,0,0),v(1.5,0,0)];
    assert(fracture::voronoi(stone,v(4,1,1),sites) == "");
    for capacity in [0.74999,0.75,0.75001] {
        var bonds: rigid::Bond[>..] = [];
        assert(fracture::bonds(bonds,stone,capacity as f32));
        for i in 24 {
            let r = spin(unit(v(1,2,3)),i*0.017453293);
            var bodies: rigid::Body[>..] = [];
            for p in stone.pieces { bodies.push(rigid::Body { brick(),rotate(r,p.center),r }); }
            var cfg = vacuum();
            cfg.impacts.push(rigid::Impact { 0,0,unit(rotate(r,v(-1,0,0))) });
            var s = rigid::State {};
            assert(rigid::solve(s,bodies[..],cfg,1.0/120,[],bonds[..]));
            assert(!s.cyclic && !s.fallback && s.stations.len == 0);
            assert(abs(s.loads[0].peak-0.75) < 1e-6);
            assert(s.visible == (if capacity < 0.75 { 1 } else { 0 }));
        }
    }
}

fn cycle() {
    // Break the weak link of a four-piece ring midway through a tick.
    // The remaining chain needs no iterative redistribution.
    var cfg = vacuum();
    cfg.hz = 100;
    cfg.max_substeps = 4;
    cfg.impacts.push(rigid::Impact { 0.15,0,v(-100,0,0) });
    var bonds: rigid::Bond[>..] = [];
    var bodies: rigid::Body[>..] = [];
    let sites = [v(-0.5,0.5,0),v(0.5,0.5,0),v(0.5,-0.5,0),v(-0.5,-0.5,0)];
    for p,i in sites {
        bodies.push(rigid::Body { rigid::Shape.Sphere { 0.3 },p });
        let next = (i+1)%4;
        let d = (sites[next]-p)*0.5;
        let strength: f32 = if i == 0 { 0.1 } else { 1000 };
        bonds.push(rigid::Bond { i,next,rigid::Anchor { d },rigid::Anchor { -d },1,strength });
    }
    var s = rigid::State {};
    assert(rigid::solve(s,bodies[..],cfg,0.15,[],bonds[..]) && s.cyclic && s.history.len == 0);
    let hit: f32 = 0.1525;
    let early = binary::f32_of_bits(binary::bits_of_f32(hit)-1);
    var events: rigid::Break[>..] = [];
    for i in 2 {
        assert(rigid::solve(s,bodies[..],cfg,early,[],bonds[..]) && s.substeps == 4);
        rigid::drain(events,s);
        assert(events.len == 0);
        assert(rigid::solve(s,bodies[..],cfg,hit,[],bonds[..]) && !s.cyclic && !s.fallback);
        rigid::drain(events,s);
        assert(events.len == 1 && events[0].time == hit && events[0].bond == 0);
        rigid::drain(events,s);
        assert(events.len == 0);
    }
}

fn twist() {
    let bodies = [rigid::Body { brick(),v(-0.5,0,0) },rigid::Body { brick(),v(0.5,0,0) }];
    let face = rigid::Bond { 0,1,rigid::Anchor { v(0.5,0,0) },rigid::Anchor { v(-0.5,0,0) },1,0.32 };
    var cfg = vacuum();
    cfg.impacts.push(rigid::Impact { 0,0,v(0,0,1),v(0,0.2,0) });
    cfg.impacts.push(rigid::Impact { 0,0,v(0,0,-1),v(0,-0.2,0) });
    var s = rigid::State {};
    assert(rigid::solve(s,bodies[..],cfg,0.03,[],[face]) && s.visible == 1);
    let e = s.history[0];
    assert(length(e.impulse) < 1e-6 && abs(length(e.couple)-0.2) < 1e-5);
    assert(abs(e.load-0.35449077) < 1e-5);
    assert(abs(rigid::pose(s,0).angular_velocity.x-2.4) < 1e-5);
    assert(abs(rigid::pose(s,1).angular_velocity.x) < 1e-5);
}

fn jade() {
    var stone = fracture::Block {};
    jade_impact::cut(stone);
    let center = v(0,1.72,0);
    var s = rigid::State {};
    var input = float3_0;
    var torque = float3_0;
    var events: rigid::Break[>..] = [];
    var count: i64 = 0;
    for tick in 68 {
        let t: f32 = tick*1.0/120;
        assert(jade_impact::strike(s,stone,center,t) && !s.fallback);
        assert(s.bonds.len == 108);
        if t <= jade_impact::STRIKE { assert(s.visible == 0); }
        for hit in s.config.impacts {
            if hit.time != t { continue; }
            let p = rigid::pose(s,hit.body);
            input += hit.impulse;
            torque += cross(p.position+rotate(p.rotation,hit.offset),hit.impulse);
        }
        rigid::drain(events,s);
        count += events.len;
        for e in events { assert(e.load > e.limit && rigid::broken(s,e.bond)); }
    }
    var released: i64 = 0;
    var detached: i64 = 0;
    var momentum = float3_0;
    var angular = float3_0;
    for b,i in s.bonds {
        if rigid::broken(s,i) { released++; }
        else { assert(s.loads[i].peak <= b.area*b.strength); }
    }
    for piece,i in stone.pieces {
        let p = rigid::pose(s,i);
        var connected = false;
        for b,j in s.bonds {
            if (b.a == i || b.b == i) && !rigid::broken(s,j) { connected = true; }
        }
        if !connected { detached++; assert(i == jade_impact::TARGET); }
        let linear = p.velocity*piece.volume;
        momentum += linear;
        angular += cross(p.position,linear)+p.angular_velocity*(0.4*piece.volume*piece.radius*piece.radius);
    }
    print("Jade released ",released," of ",s.bonds.len," faces, detached ",detached,
          " pieces, linear error ",distance(input,momentum),", angular error ",distance(torque,angular));
    assert(released > 0 && released == count && released == s.visible && detached == 1);
    assert(distance(input,momentum) < 0.00001 && distance(torque,angular) < 0.0001);
    var direct = rigid::State {};
    assert(jade_impact::strike(direct,stone,center,67.0/120));
    assert(direct.history == s.history);
    for i in stone.pieces.len { assert(rigid::pose(s,i) == rigid::pose(direct,i)); }
    assert(jade_impact::strike(direct,stone,center,67.0/120,2));
    assert(direct.visible == 0);
}

fn main() {
    cuts();
    chain();
    thresholds();
    cycle();
    projectile();
    twist();
    jade();
}
