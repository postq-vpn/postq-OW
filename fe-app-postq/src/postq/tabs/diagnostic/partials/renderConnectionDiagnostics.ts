import { renderButton } from '../../../../partials';

type Check = {
  id: string;
  status: string;
};

type DiagnosticsStatus = {
  error?: string;
  job_id?: string;
  state?: 'running' | 'completed' | 'partial' | 'cancelled' | 'failed';
  step?: number;
  percent?: number;
  elapsed?: number;
  result?: string;
  checks?: Check[];
};

export function renderConnectionDiagnostics() {
  const title = E('b', {}, _('Extended connection diagnostics'));
  const progress = E('progress', { max: 100, value: 0, hidden: true });
  const summary = E('ul');
  const message = E('div');
  message.setAttribute('role', 'status');
  const actions = E('div', {
    class: 'pdk_diagnostic-page__support-report__actions',
  });
  const root = E('div', { class: 'card pdk_diagnostic-page__support-report' }, [
    title,
    E(
      'p',
      {},
      _(
        'Runs network checks for up to 180 seconds and up to 20 MiB of test payload. Network overhead is extra.',
      ),
    ),
    actions,
    progress,
    message,
    summary,
  ]);
  const session = L.env.sessionid;
  const exec = rpc.declare<{ stdout?: string }>({
    object: 'file',
    method: 'exec',
    params: ['command', 'params'],
    nobatch: true,
  });
  const stages = [
    _('System and core'),
    _('Active outbound'),
    _('DNS'),
    _('Web endpoints'),
    _('Routing and firewall'),
    _('Journal and archive'),
  ];
  const checks: Record<string, string> = {
    outbound: _('Active outbound'),
    dns: _('DNS'),
    services: _('Web endpoints'),
    connectivity: _('VPN connection'),
    transport: _('Transport stability'),
  };
  const states: Record<string, string> = {
    completed: _('Collection finished'),
    partial: _('Partial collection'),
    cancelled: _('Collection cancelled'),
    failed: _('Archive creation failed'),
  };
  const results: Record<string, string> = {
    worker_stopped: _('The collection worker stopped unexpectedly.'),
    selector_changed: _('The active outbound changed during collection.'),
    limited: _('The checks do not verify client traffic through the VPN.'),
    insufficient_data: _('The checks could not confirm the active outbound.'),
  };
  const errors: Record<string, string> = {
    busy: _('A collection is already running or a result is in use.'),
    forbidden: _('The LuCI session cannot access diagnostics.'),
    low_resources: _(
      'There is insufficient temporary space or available memory.',
    ),
    worker_stopped: _('The collection worker stopped unexpectedly.'),
    unavailable: _(
      'The router could not prepare temporary diagnostic storage.',
    ),
  };
  let status: DiagnosticsStatus = {};
  let busy = false;

  async function call(action: string, job = '') {
    const reply = await exec('/usr/bin/postq', [
      `diagnostics_${action}`,
      session,
      job,
    ]);
    return JSON.parse(reply?.stdout || '{}') as DiagnosticsStatus;
  }

  function download() {
    if (!status.job_id) return;
    const form = E(
      'form',
      {
        method: 'post',
        action: L.env.scriptname.replace(/\/[^/]*$/, '/postq-diagnostics'),
        hidden: true,
      },
      [
        E('input', { type: 'hidden', name: 'session', value: session }),
        E('input', { type: 'hidden', name: 'job', value: status.job_id }),
      ],
    );
    root.querySelector('form')?.remove();
    root.append(form);
    form.submit();
  }

  function render(note = '') {
    const running = status.state === 'running';
    const ready =
      status.state && status.state in states && status.state !== 'failed';
    progress.hidden = !running;
    progress.value = status.percent ?? 0;
    const stage = stages[status.step ?? 0] ?? stages[stages.length - 1];
    message.textContent =
      note ||
      (running
        ? `${stage} · ${status.percent ?? 0}% · ${status.elapsed ?? 0} ${_('s')}`
        : [
            states[status.state ?? ''],
            results[status.result ?? ''],
            ready && _('Review the archive before sharing it.'),
          ]
            .filter(Boolean)
            .join(' '));
    summary.replaceChildren(
      ...(status.checks ?? []).map(({ id, status: checkStatus }) =>
        E('li', {}, `${checks[id] ?? id} · ${checkStatus}`),
      ),
    );
    const buttons = [];
    if (!running) {
      buttons.push(
        renderButton({
          text: _('Start diagnostics'),
          onClick: () => void act('start'),
        }),
      );
    } else {
      buttons.push(
        renderButton({ text: _('Cancel'), onClick: () => void act('cancel') }),
      );
    }
    if (ready) {
      buttons.push(
        renderButton({ text: _('Download report'), onClick: download }),
      );
    }
    if (status.job_id && !running) {
      buttons.push(
        renderButton({
          text: _('Delete result'),
          onClick: () => void act('delete'),
        }),
      );
    }
    actions.replaceChildren(...buttons);
  }

  async function poll() {
    if (!root.isConnected) return;
    if (!busy) {
      busy = true;
      try {
        const next = await call('status');
        if (!next.error || next.error === 'not_found') {
          status = next;
          render();
        } else if (next.error === 'worker_stopped') {
          status = { ...status, state: 'failed' };
          render(errors.worker_stopped);
        } else {
          render(
            errors[next.error] ?? _('Could not read connection diagnostics.'),
          );
        }
      } catch {
        render(_('Could not read connection diagnostics.'));
      } finally {
        busy = false;
      }
    }
    window.setTimeout(poll, status.state === 'running' ? 1000 : 5000);
  }

  async function act(action: 'start' | 'cancel' | 'delete') {
    if (busy) return;
    busy = true;
    try {
      const next = await call(action, status.job_id);
      if (next.error) {
        render(
          errors[next.error] ?? _('Could not update connection diagnostics.'),
        );
      } else if (action === 'cancel') {
        render(_('Cancelling diagnostics…'));
      } else {
        status = next;
        render();
      }
    } catch {
      render(_('Could not update connection diagnostics.'));
    } finally {
      busy = false;
    }
  }

  render();
  window.setTimeout(poll, 0);

  return root;
}
