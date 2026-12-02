import { renderButton } from '../../../../partials';
import { PostQShellMethods } from '../../../methods';
import { logger } from '../../../services';
import { showToast } from '../../../../helpers/showToast';

const MSS_PRESETS = [
  { value: '0', label: _('Off') },
  { value: '1200', label: '1200' },
  { value: '1300', label: '1300' },
  { value: '1400', label: '1400' },
];

const QUIC_MODES = [
  { value: '0', label: _('Off') },
  { value: '1', label: _('Tunnel only') },
  { value: 'all', label: _('All (tunnel + direct)') },
];

export function renderTroubleshootingToggles() {
  let tproxyUdp = '1';
  let mssClamp = '0';
  let disableQuic = '0';
  let applying = false;

  const udpToggleWrap = E('div', { class: 'pdk_troubleshooting__row' });
  const quicWrap = E('div', { class: 'pdk_troubleshooting__row' });
  const mssWrap = E('div', { class: 'pdk_troubleshooting__row' });
  const actionsWrap = E('div', { class: 'pdk_troubleshooting__actions' });

  const root = E('div', { class: 'card pdk_troubleshooting' }, [
    E('b', {}, _('Troubleshooting options')),
    udpToggleWrap,
    quicWrap,
    mssWrap,
    actionsWrap,
  ]);

  function renderUdpToggle() {
    const checkbox = E('input', {
      type: 'checkbox',
    }) as HTMLInputElement;
    checkbox.checked = tproxyUdp !== '0';
    checkbox.addEventListener('change', () => {
      tproxyUdp = checkbox.checked ? '1' : '0';
      if (tproxyUdp === '0' && disableQuic === '0') {
        disableQuic = '1';
        renderQuicSelect();
      }
    });

    const track = E('span', { class: 'pdk_troubleshooting__switch__track' });
    const switchEl = E('div', { class: 'pdk_troubleshooting__switch' }, [
      checkbox,
      track,
    ]);

    udpToggleWrap.replaceChildren(
      E('label', { class: 'pdk_troubleshooting__label' }, [
        switchEl,
        E('span', {}, _('UDP tproxy')),
      ]),
      E('p', { class: 'pdk_troubleshooting__hint' }, [
        _(
          'Disabling forces YouTube / Instagram to use TCP. When turned off, Block QUIC is automatically set to Tunnel only.',
        ),
      ]),
    );
  }

  function renderQuicSelect() {
    const select = E('select', {
      class: 'cbi-input-select pdk_troubleshooting__select',
    }) as HTMLSelectElement;

    for (const mode of QUIC_MODES) {
      const opt = E(
        'option',
        { value: mode.value },
        mode.label,
      ) as HTMLOptionElement;
      if (mode.value === disableQuic) {
        opt.selected = true;
      }
      select.appendChild(opt);
    }

    select.addEventListener('change', () => {
      disableQuic = select.value;
    });

    quicWrap.replaceChildren(
      E('label', { class: 'pdk_troubleshooting__label--select' }, [
        E('span', {}, _('Block QUIC')),
        select,
      ]),
      E('p', { class: 'pdk_troubleshooting__hint' }, [
        _(
          'Tunnel only: block QUIC for proxied traffic; direct connections work normally. All: block QUIC for all traffic including sites that bypass the VPN.',
        ),
      ]),
    );
  }

  function renderMssSelect() {
    const select = E('select', {
      class: 'cbi-input-select pdk_troubleshooting__select',
    }) as HTMLSelectElement;

    for (const preset of MSS_PRESETS) {
      const opt = E(
        'option',
        { value: preset.value },
        preset.label,
      ) as HTMLOptionElement;
      if (preset.value === mssClamp) {
        opt.selected = true;
      }
      select.appendChild(opt);
    }

    select.addEventListener('change', () => {
      mssClamp = select.value;
    });

    mssWrap.replaceChildren(
      E('label', { class: 'pdk_troubleshooting__label--select' }, [
        E('span', {}, _('TCP MSS clamp')),
        select,
      ]),
      E('p', { class: 'pdk_troubleshooting__hint' }, [
        _(
          'Reduce TCP segment size through the tunnel. Off = 0. Try 1200–1300 for video stalls.',
        ),
      ]),
    );
  }

  function renderActions(loading = false) {
    actionsWrap.replaceChildren(
      renderButton({
        text: loading ? _('Applying…') : _('Apply and restart'),
        loading,
        disabled: loading,
        onClick: () => void applyAndRestart(),
      }),
    );
  }

  async function applyAndRestart() {
    if (applying) return;
    applying = true;
    renderActions(true);

    try {
      await uci.load('postq');
      uci.set('postq', 'settings', 'tproxy_udp', tproxyUdp);
      uci.set('postq', 'settings', 'disable_quic', disableQuic);
      uci.set('postq', 'settings', 'mss_clamp', mssClamp);
      await uci.save();
      await uci.commit('postq');
      await PostQShellMethods.restart();
      showToast(_('Settings applied. Restarting…'), 'success');
    } catch (e) {
      logger.error('[TROUBLESHOOTING]', 'applyAndRestart', e);
      showToast(_('Failed to apply settings'), 'error');
    } finally {
      applying = false;
      renderActions(false);
    }
  }

  async function init() {
    try {
      await uci.load('postq');
      const udpVal = uci.get('postq', 'settings', 'tproxy_udp');
      const quicVal = uci.get('postq', 'settings', 'disable_quic');
      const mssVal = uci.get('postq', 'settings', 'mss_clamp');
      tproxyUdp = typeof udpVal === 'string' ? udpVal : '1';
      disableQuic = typeof quicVal === 'string' ? quicVal : '0';
      mssClamp = typeof mssVal === 'string' ? mssVal : '0';

      if (!QUIC_MODES.find((m) => m.value === disableQuic)) {
        disableQuic = '0';
      }
      if (!MSS_PRESETS.find((p) => p.value === mssClamp)) {
        mssClamp = '0';
      }
    } catch (e) {
      logger.error('[TROUBLESHOOTING]', 'init - could not load UCI', e);
    }

    renderUdpToggle();
    renderQuicSelect();
    renderMssSelect();
    renderActions();
  }

  void init();

  return root;
}
