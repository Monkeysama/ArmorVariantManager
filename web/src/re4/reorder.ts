import { onBeforeUnmount, shallowRef } from 'vue';

// 拖动排序。不用 HTML5 原生拖放：REFF 是 WebView2 离屏渲染、鼠标由插件转发，宿主没有接系统级的
// OLE 拖放，一开始原生拖动页面就卡在拖动状态里。这里只用 pointer 事件：在手柄上按下，
// 移动时按指针位置找落点，松开时提交。监听挂在 window 上，不依赖 setPointerCapture。
//
// itemSelector 选出参与排序的条目(按页面顺序);onMove(from, to) 的下标从 0 开始,to 是移动后的位置。
export function usePointerReorder(itemSelector: string, onMove: (from: number, to: number) => unknown) {
  const from = shallowRef(-1);
  const drop = shallowRef<{ index: number; after: boolean } | null>(null);
  let startY = 0, moved = false;

  const items = () => Array.from(document.querySelectorAll<HTMLElement>(itemSelector));
  // 收起的条目不参与落点,下标仍按全部条目算
  const shown = () => items().map((el, index) => ({ r: el.getBoundingClientRect(), index })).filter(x => x.r.height > 0);
  function locate(y: number) {
    const list = shown();
    for (const [n, { r, index }] of list.entries()) {
      if (y < r.bottom || n === list.length - 1) return { index, after: y > r.top + r.height / 2 };
    }
    return null;
  }
  function onPointerMove(e: PointerEvent) {
    if (from.value < 0) return;
    if (!moved && Math.abs(e.clientY - startY) < 4) return;
    moved = true;
    e.preventDefault();
    drop.value = locate(e.clientY);
  }
  function stop() {
    window.removeEventListener('pointermove', onPointerMove);
    window.removeEventListener('pointerup', onPointerUp);
    window.removeEventListener('pointercancel', cancel);
    window.removeEventListener('keydown', onKey);
    document.body.classList.remove('re4-reordering');
    from.value = -1; drop.value = null; moved = false;
  }
  function cancel() { stop(); }
  function onKey(e: KeyboardEvent) { if (e.key === 'Escape') stop(); }
  function onPointerUp() {
    const f = from.value, d = drop.value, did = moved, all = items().length;
    // 放在某条后面 = 放在下一个看得见的条目前面,跳过它收起的分件
    const after = (index: number) => shown().find(x => x.index > index)?.index ?? all;
    const next = d ? after(d.index) : 0, own = after(f);
    stop();
    if (!did || f < 0 || !d) return;
    let to = d.after ? next : d.index;
    if (to >= f && to <= own) return;   // 看上去没换位置,不越过自己收起的分件
    if (to > f) to--;
    if (to !== f) void onMove(f, to);
  }
  function start(e: PointerEvent, index: number) {
    if (e.button !== 0) return;
    e.preventDefault();
    stop();
    from.value = index; startY = e.clientY; moved = false;
    document.body.classList.add('re4-reordering');
    window.addEventListener('pointermove', onPointerMove);
    window.addEventListener('pointerup', onPointerUp);
    window.addEventListener('pointercancel', cancel);
    window.addEventListener('keydown', onKey);
  }
  onBeforeUnmount(stop);
  return { from, drop, start };
}
