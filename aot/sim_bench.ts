// Generic typed 3D-entity simulation benchmark for AOT differential and WASM size/speed ratchets.
class Vec3 {
  x: number;
  y: number;
  z: number;
  constructor(x: number, y: number, z: number) {
    this.x = x;
    this.y = y;
    this.z = z;
  }
  add(o: Vec3): Vec3 {
    return new Vec3(this.x + o.x, this.y + o.y, this.z + o.z);
  }
  sub(o: Vec3): Vec3 {
    return new Vec3(this.x - o.x, this.y - o.y, this.z - o.z);
  }
  scale(s: number): Vec3 {
    return new Vec3(this.x * s, this.y * s, this.z * s);
  }
  lenSq(): number {
    return this.x * this.x + this.y * this.y + this.z * this.z;
  }
}

interface Entity {
  id: number;
  team: number;
  alive: boolean;
  pos: Vec3;
  vel: Vec3;
  hp: number;
  score: number;
}

const TICKS = 60000;

function makeEntities(): Entity[] {
  const out: Entity[] = [];
  for (let i = 0; i < 12; i++) {
    const angle = (i / 12) * Math.PI * 2;
    out.push({
      id: i,
      team: i & 1,
      alive: true,
      pos: new Vec3(Math.cos(angle) * 600, Math.sin(angle) * 600, 100 + (i % 3) * 40),
      vel: new Vec3(-Math.sin(angle) * 260, Math.cos(angle) * 260, 0),
      hp: 1000,
      score: 0,
    });
  }
  return out;
}

function step(entities: Entity[], tick: number): number {
  const DT = 1 / 64;
  const ARENA = 2048;
  let checksum = 0;
  for (let i = 0; i < entities.length; i++) {
    if (!entities[i].alive) continue;
    entities[i].pos = entities[i].pos.add(entities[i].vel.scale(DT));
    if (entities[i].pos.x > ARENA || entities[i].pos.x < -ARENA) {
      entities[i].vel = new Vec3(-entities[i].vel.x, entities[i].vel.y, entities[i].vel.z);
    }
    if (entities[i].pos.y > ARENA || entities[i].pos.y < -ARENA) {
      entities[i].vel = new Vec3(entities[i].vel.x, -entities[i].vel.y, entities[i].vel.z);
    }
    const d = entities[i].pos.sub(new Vec3(0, 0, 100));
    const near = entities.filter((q) => q.team !== entities[i].team && q.pos.sub(entities[i].pos).lenSq() < 250000);
    if (near.some((q) => q.hp > 500)) {
      entities[i].score += near.length;
    }
    checksum = (checksum + Math.round(d.lenSq()) + entities[i].score + tick) | 0;
  }
  return checksum;
}

function runBench(ticks: number): number {
  const entities = makeEntities();
  let total = 0;
  for (let t = 1; t <= ticks; t++) {
    total = (total + step(entities, t)) | 0;
  }
  return total;
}

console.log(runBench(TICKS));
