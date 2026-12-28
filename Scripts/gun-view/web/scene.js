// The 3D room, in metres. The TV faces +z with its centre at x = 0, z = 0;
// players stand at positive z, so the TV's right is +x.
import * as THREE from 'three';
import { OrbitControls } from './vendor/OrbitControls.js';

const TRAIL_POINTS = 90;
const SHOT_MARKS = 12;

function box(width, height, depth, color, x = 0, y = 0, z = 0) {
  const mesh = new THREE.Mesh(
    new THREE.BoxGeometry(width, height, depth),
    new THREE.MeshStandardMaterial({ color, roughness: 0.6 }));
  mesh.position.set(x, y, z);
  return mesh;
}

/** A pistol whose barrel lies on the group's +z axis, the way lookAt() turns it. */
function gunModel(color) {
  const gun = new THREE.Group();
  const grip = box(0.035, 0.13, 0.05, color, 0, -0.085, -0.07);
  grip.rotation.x = 0.25;
  gun.add(
    box(0.04, 0.05, 0.26, color, 0, 0, 0.02),
    box(0.03, 0.03, 0.04, 0xff6a1a, 0, 0, 0.17),
    box(0.012, 0.035, 0.012, 0x15171b, 0, -0.04, -0.015),
    box(0.008, 0.012, 0.02, 0x15171b, 0, 0.03, 0.12),
    grip);
  return gun;
}

class GunView {
  constructor(scene, color) {
    this.model = gunModel(color);
    this.beam = new THREE.Line(
      new THREE.BufferGeometry().setFromPoints([new THREE.Vector3(), new THREE.Vector3()]),
      new THREE.LineBasicMaterial({ color, transparent: true }));
    this.dot = new THREE.Mesh(new THREE.CircleGeometry(0.014, 24), new THREE.MeshBasicMaterial({ color }));
    this.trail = new THREE.Line(new THREE.BufferGeometry(), new THREE.LineBasicMaterial({ color, transparent: true, opacity: 0.55 }));
    this.marks = Array.from({ length: SHOT_MARKS }, () => {
      const mark = new THREE.Mesh(new THREE.RingGeometry(0.018, 0.024, 24), new THREE.MeshBasicMaterial({ color }));
      mark.visible = false;
      return mark;
    });
    this.beam.frustumCulled = this.trail.frustumCulled = false;
    this.aims = [];
    this.shots = [];
    this.shotCount = null;
    scene.add(this.model, this.beam, this.dot, this.trail, ...this.marks);
  }

  update(gun, stand, toWorld) {
    this.model.visible = gun.connected;
    this.model.position.set(stand.x, stand.y, stand.z);

    if (gun.aim) this.aims.push(gun.aim);
    else this.aims = [];
    if (this.aims.length > TRAIL_POINTS) this.aims.shift();
    // The first snapshot only sets the baseline: older shots are not new.
    if (this.shotCount !== null && gun.shots > this.shotCount && gun.lastShot) this.shots.unshift(gun.lastShot);
    this.shotCount = gun.shots;
    this.shots.length = Math.min(this.shots.length, SHOT_MARKS);

    const aiming = Boolean(gun.connected && gun.aim);
    this.beam.visible = this.dot.visible = this.trail.visible = aiming;
    this.marks.forEach((mark, index) => {
      mark.visible = index < this.shots.length;
      if (mark.visible) mark.position.copy(toWorld(this.shots[index], 0.004));
    });
    if (!aiming) {
      this.model.lookAt(stand.x, stand.y, 0);
      return;
    }
    const target = toWorld(gun.aim, 0.006);
    this.model.lookAt(target);
    this.dot.position.copy(target);
    const pulled = gun.buttons & 1;
    this.dot.scale.setScalar(pulled ? 2 : 1);
    this.beam.material.opacity = pulled ? 1 : 0.45;
    const line = this.beam.geometry.attributes.position;
    line.setXYZ(0, stand.x, stand.y, stand.z);
    line.setXYZ(1, target.x, target.y, target.z);
    line.needsUpdate = true;
    this.trail.geometry.dispose();
    this.trail.geometry = new THREE.BufferGeometry().setFromPoints(this.aims.map(aim => toWorld(aim, 0.003)));
  }
}

export class Room {
  constructor(container, colors) {
    this.container = container;
    this.renderer = new THREE.WebGLRenderer({ antialias: true });
    this.renderer.setPixelRatio(window.devicePixelRatio);
    container.append(this.renderer.domElement);
    this.scene = new THREE.Scene();
    this.scene.background = new THREE.Color(0x14161a);
    this.camera = new THREE.PerspectiveCamera(45, 1, 0.05, 50);
    this.controls = new OrbitControls(this.camera, this.renderer.domElement);

    const sun = new THREE.DirectionalLight(0xffffff, 2);
    sun.position.set(2, 4, 5);
    this.scene.add(new THREE.HemisphereLight(0xffffff, 0x404550, 1.6), sun);
    this.scene.add(new THREE.GridHelper(8, 16, 0x4a505c, 0x2a2e36));

    this.tv = new THREE.Group();
    this.scene.add(this.tv);
    this.guns = Object.fromEntries(Object.entries(colors).map(([player, color]) => [player, new GunView(this.scene, color)]));
    this.resetCamera();
    new ResizeObserver(() => this.resize()).observe(container);
    this.resize();
  }

  setTV({ inches, aspect, tvHeight }) {
    const diagonal = inches * 0.0254;
    this.size = { height: diagonal / Math.hypot(aspect, 1), centre: tvHeight };
    this.size.width = this.size.height * aspect;
    const { width, height } = this.size;
    for (const part of [...this.tv.children]) {
      part.geometry.dispose();
      this.tv.remove(part);
    }
    const screen = new THREE.Mesh(new THREE.PlaneGeometry(width, height), new THREE.MeshBasicMaterial({ color: 0x26384a }));
    const guides = [];
    for (const step of [0, 0.25, 0.5, 0.75, 1]) {
      const x = (step - 0.5) * width, y = (step - 0.5) * height;
      guides.push(-width / 2, y, 0.002, width / 2, y, 0.002, x, -height / 2, 0.002, x, height / 2, 0.002);
    }
    const lines = new THREE.LineSegments(
      new THREE.BufferGeometry().setAttribute('position', new THREE.Float32BufferAttribute(guides, 3)),
      new THREE.LineBasicMaterial({ color: 0x4d6a85 }));
    this.tv.add(box(width + 0.04, height + 0.04, 0.05, 0x0a0b0d, 0, 0, -0.027), screen, lines);
    this.tv.position.y = tvHeight;
  }

  setGun(player, gun, stand) {
    this.guns[player].update(gun, stand, (aim, lift) => new THREE.Vector3(
      (aim[0] - 0.5) * this.size.width,
      this.size.centre + (0.5 - aim[1]) * this.size.height,
      lift));
  }

  resetCamera() {
    this.camera.position.set(1.9, 2.1, 3.7);
    this.controls.target.set(-0.15, 1.1, 0.8);
    this.controls.update();
  }

  resize() {
    const { clientWidth: width, clientHeight: height } = this.container;
    this.renderer.setSize(width, height);
    this.camera.aspect = width / height;
    this.camera.updateProjectionMatrix();
  }

  render() { this.renderer.render(this.scene, this.camera); }
}
