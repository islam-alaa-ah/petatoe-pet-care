/* OBL-06: presentation only. The existing screen owns data, permissions and commands. */
(function () {
  'use strict';
  const media = window.matchMedia('(max-width: 767px)');
  const roleMarker = 'data-obl-mobile-role';
  let active = false, frame = 0, observer = null, root = null, dialog = null;
  let filterGroup = null, filterForm = null, periodNote = null, filterTitle = null;
  let hadDialogStyle = false;

  function role(node, value) {
    if (node && !node.hasAttribute('role')) {
      node.setAttribute('role', value);
      node.setAttribute(roleMarker, '');
    }
  }

  function annotate(surface) {
    surface?.querySelectorAll('.obl-table').forEach(table => {
      const headers = [...table.querySelectorAll('thead th')];
      const labels = headers.map(th => (th.textContent || '').replace(/\s+/g, ' ').trim());
      if (!labels.length || labels.some(label => !label)) return;
      role(table, 'table');
      table.querySelectorAll('thead,tbody,tfoot').forEach(node => role(node, 'rowgroup'));
      table.querySelectorAll('tr').forEach(node => role(node, 'row'));
      headers.forEach(node => role(node, 'columnheader'));
      table.querySelectorAll('tfoot th').forEach(node => role(node, 'rowheader'));
      table.querySelectorAll('tbody td,tfoot td').forEach(node => role(node, 'cell'));
      table.querySelectorAll('tbody tr').forEach(row => {
        let index = 0;
        [...row.children].forEach(cell => {
          const span = Math.max(1, Number(cell.getAttribute('colspan')) || 1);
          if (span === 1 && labels[index]) {
            if (cell.getAttribute('data-obl-mobile-label') !== labels[index]) cell.setAttribute('data-obl-mobile-label', labels[index]);
          } else {
            cell.removeAttribute('data-obl-mobile-label');
          }
          index += span;
        });
      });
      if (!table.hasAttribute('data-obl-mobile-cards')) table.setAttribute('data-obl-mobile-cards', 'true');
    });
  }

  function groupFilters() {
    if (!filterGroup) {
      filterForm = root?.querySelector('#oblFilterForm');
      periodNote = root?.querySelector('#oblPeriodNote');
      if (!filterForm || !periodNote || filterForm.parentNode !== periodNote.parentNode) return;
      const focused = document.activeElement;
      filterGroup = document.createElement('details');
      filterGroup.className = 'obl-mobile-filters';
      filterGroup.open = true;
      filterTitle = document.createElement('summary');
      filterGroup.append(filterTitle);
      filterForm.before(filterGroup);
      filterGroup.append(filterForm, periodNote);
      if (focused && filterForm.contains(focused)) focused.focus({preventScroll: true});
    }
    const label = window.PetatoeLocalization?.t?.('obligations.export.filters');
    if (label && filterTitle.textContent !== label) filterTitle.textContent = label;
  }

  function viewport() {
    if (!dialog) return;
    const view = window.visualViewport;
    const usable = view && Math.abs((view.scale || 1) - 1) < 0.05;
    const height = Math.max(1, usable ? view.height : window.innerHeight);
    const inset = usable ? Math.max(0, window.innerHeight - view.height - view.offsetTop) : 0;
    dialog.style.setProperty('--obl-mobile-viewport-height', `${height}px`);
    dialog.style.setProperty('--obl-mobile-keyboard-inset', `${inset}px`);
  }

  function refresh() {
    frame = 0;
    if (!active) return;
    groupFilters();
    annotate(root);
    annotate(dialog);
    viewport();
  }

  function schedule() {
    if (active && !frame) frame = window.requestAnimationFrame(refresh);
  }

  function restore(surface) {
    surface?.querySelectorAll('[data-obl-mobile-label]').forEach(node => node.removeAttribute('data-obl-mobile-label'));
    surface?.querySelectorAll('[data-obl-mobile-cards]').forEach(node => node.removeAttribute('data-obl-mobile-cards'));
    surface?.querySelectorAll(`[${roleMarker}]`).forEach(node => {
      node.removeAttribute('role');
      node.removeAttribute(roleMarker);
    });
  }

  function deactivate() {
    active = false;
    observer?.disconnect();
    observer = null;
    if (frame) window.cancelAnimationFrame(frame);
    frame = 0;
    window.removeEventListener('resize', schedule);
    window.visualViewport?.removeEventListener('resize', schedule);
    window.visualViewport?.removeEventListener('scroll', schedule);
    restore(root);
    restore(dialog);
    if (filterGroup) {
      const focused = document.activeElement;
      filterGroup.replaceWith(filterForm, periodNote);
      if (focused && filterForm.contains(focused)) focused.focus({preventScroll: true});
    }
    dialog?.style.removeProperty('--obl-mobile-viewport-height');
    dialog?.style.removeProperty('--obl-mobile-keyboard-inset');
    if (dialog && !hadDialogStyle && !dialog.style.length) dialog.removeAttribute('style');
    root = dialog = filterGroup = filterForm = periodNote = filterTitle = null;
  }

  function sync() {
    if (!media.matches) {
      if (active) deactivate();
      return;
    }
    if (active) return schedule();
    root = document.getElementById('obligationsView');
    dialog = document.getElementById('oblDialog');
    hadDialogStyle = dialog?.hasAttribute('style') || false;
    if (!root) return;
    active = true;
    // Observe only the two owned surfaces; attribute updates below cannot loop.
    observer = new MutationObserver(schedule);
    observer.observe(root, {childList: true, subtree: true, characterData: true});
    if (dialog) observer.observe(dialog, {childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ['open']});
    window.addEventListener('resize', schedule);
    window.visualViewport?.addEventListener('resize', schedule);
    window.visualViewport?.addEventListener('scroll', schedule);
    refresh();
  }

  ['petatoe-language-changed', 'petatoe-localization-updated'].forEach(name => window.addEventListener(name, schedule));
  window.addEventListener('kyum-view-changed', event => {
    if (event.detail?.view === 'obligations') sync();
  });
  if (media.addEventListener) media.addEventListener('change', sync);
  else media.addListener?.(sync);
  window.ObligationsMobile = Object.freeze({version: '18.56.152-OBL06-MOBILE'});
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', sync, {once: true});
  else sync();
})();
