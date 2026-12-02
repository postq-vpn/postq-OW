// language=CSS
export const styles = `

#cbi-postq-diagnostic-_mount_node > div {
    width: 100%;
}

#cbi-postq-diagnostic > h3 {
    display: none;
}

.pdk_diagnostic-page {
    display: grid;
    grid-template-columns: 2fr 1fr;
    grid-column-gap: 10px;
    align-items: start;
}

@media (max-width: 800px) {
    .pdk_diagnostic-page {
        grid-template-columns: 1fr;
    }
}

.pdk_diagnostic-page__right-bar {
    display: grid;
    grid-template-columns: 1fr;
    grid-row-gap: 10px;
}

.pdk_diagnostic-page__right-bar__wiki {
    display: grid;
    grid-template-columns: auto;
    grid-row-gap: 10px;
}

.pdk_diagnostic-page__right-bar__wiki--warning {
    border: 2px var(--warn-color-medium, orange) solid;
}
.pdk_diagnostic-page__right-bar__wiki--error {
    border: 2px var(--error-color-medium, red) solid;
}

.pdk_diagnostic-page__right-bar__wiki__content {
    display: grid;
    grid-template-columns: 1fr 5fr;
    grid-column-gap: 10px;
}

.pdk_diagnostic-page__right-bar__wiki__texts {}

.pdk_diagnostic-page__right-bar__actions {
    display: grid;
    grid-template-columns: auto;
    grid-row-gap: 10px;
}

.pdk_diagnostic-page__right-bar__system-info {
    display: grid;
    grid-template-columns: auto;
    grid-row-gap: 10px;
}

.pdk_diagnostic-page__right-bar__system-info__title {

}

.pdk_diagnostic-page__right-bar__system-info__row {
    display: grid;
    grid-template-columns: auto 1fr;
    grid-column-gap: 5px;
}

.pdk_diagnostic-page__right-bar__system-info__row__tag {
    padding: 2px 4px;
    border: 1px transparent solid;
    border-radius: 4px;
    margin-left: 5px;
}

.pdk_diagnostic-page__right-bar__system-info__row__tag--warning {
    border: 1px var(--warn-color-medium, orange) solid;
    color: var(--warn-color-medium, orange);
}

.pdk_diagnostic-page__right-bar__system-info__row__tag--success {
    border: 1px var(--success-color-medium, green) solid;
    color: var(--success-color-medium, green);
}

.pdk_diagnostic-page__left-bar {
    display: grid;
    grid-template-columns: 1fr;
    grid-row-gap: 10px;
}

.pdk_diagnostic-page__run_check_wrapper {}

.pdk_diagnostic-page__run_check_wrapper button {
    width: 100%;
}

.pdk_diagnostic-page__checks {
    display: grid;
    grid-template-columns: 1fr;
    grid-row-gap: 10px;
}

.pdk_diagnostic_alert {
    display: grid;
    grid-template-columns: 24px 1fr;
    grid-column-gap: 10px;
    align-items: center;
}

.pdk_diagnostic_alert--loading {
    border: 2px var(--primary-color-high, dodgerblue) solid;
}

.pdk_diagnostic_alert--warning {
    border: 2px var(--warn-color-medium, orange) solid;
    color: var(--warn-color-medium, orange);
}

.pdk_diagnostic_alert--error {
    border: 2px var(--error-color-medium, red) solid;
    color: var(--error-color-medium, red);
}

.pdk_diagnostic_alert--success {
    border: 2px var(--success-color-medium, green) solid;
    color: var(--success-color-medium, green);
}

.pdk_diagnostic_alert--skipped {}

.pdk_diagnostic_alert__icon {}

.pdk_diagnostic_alert__content {}

.pdk_diagnostic_alert__title {
    display: block;
}

.pdk_diagnostic_alert__description {}

.pdk_diagnostic_alert__summary {
    margin-top: 10px;
}

.pdk_diagnostic_alert__summary__item {
    display: grid;
    grid-template-columns: 16px auto 1fr;
    grid-column-gap: 10px;
}

.pdk_diagnostic_alert__summary__item--error {
    color: var(--error-color-medium, red);
}

.pdk_diagnostic_alert__summary__item--warning {
    color: var(--warn-color-medium, orange);
}

.pdk_diagnostic_alert__summary__item--success {
    color: var(--success-color-medium, green);
}

.pdk_diagnostic_alert__summary__item__icon {
    width: 16px;
    height: 16px;
}

.pdk_diagnostic-page__route-check {
    display: grid;
    grid-template-columns: minmax(0, 1fr);
    grid-row-gap: 8px;
}

.pdk_diagnostic-page__route-check__input {
    width: 100%;
    box-sizing: border-box;
}

.pdk_diagnostic-page__route-check__hint {
    opacity: 0.75;
    font-size: 0.9em;
}

.pdk_diagnostic-page__route-check__result {
    display: grid;
    grid-row-gap: 4px;
    overflow-wrap: anywhere;
}

.pdk_diagnostic-page__snapshots {
    display: grid;
    grid-template-columns: minmax(0, 1fr);
    grid-row-gap: 8px;
}

.pdk_diagnostic-page__snapshots__hint {
    opacity: 0.75;
    font-size: 0.9em;
}

.pdk_diagnostic-page__support-report {
    display: grid;
    grid-template-columns: minmax(0, 1fr);
    grid-row-gap: 8px;
}

.pdk_diagnostic-page__support-report__hint {
    opacity: 0.75;
    font-size: 0.9em;
}

.pdk_diagnostic-page__support-report__actions {
    display: flex;
    gap: 8px;
}

.pdk_diagnostic-page__snapshots__list {
    display: grid;
    grid-row-gap: 6px;
}

.pdk_diagnostic-page__snapshots__row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
}

.pdk_troubleshooting {
    display: grid;
    grid-template-columns: minmax(0, 1fr);
    gap: 10px;
}

.pdk_troubleshooting__row {
    display: grid;
    gap: 5px;
    padding-top: 8px;
    border-top: 1px solid var(--rd-divider, rgba(33, 32, 35, 0.05));
}

.pdk_troubleshooting__label {
    display: flex;
    align-items: center;
    gap: 8px;
    font-weight: 500;
    cursor: pointer;
}

.pdk_troubleshooting__label--select {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 8px;
    font-weight: 500;
}

.pdk_troubleshooting__select {
    width: 7em;
}

.pdk_troubleshooting__hint {
    font-size: 0.875em;
    opacity: 0.75;
    line-height: 1.4;
}

.pdk_troubleshooting__actions {
    margin-top: 2px;
}

/* Toggle switch — mirrors .pq-ipv6__switch from postq.css */
.pdk_troubleshooting__switch {
    position: relative;
    flex: 0 0 44px;
    height: 26px;
    flex-shrink: 0;
}

.pdk_troubleshooting__switch input[type="checkbox"] {
    position: absolute;
    z-index: 1;
    inset: -9px 0;
    width: 100%;
    height: 44px;
    margin: 0;
    opacity: 0;
    cursor: pointer;
}

.pdk_troubleshooting__switch__track {
    display: block;
    height: 100%;
    padding: 2px;
    border-radius: 999px;
    background: var(--rd-chip-hover, #e9e9e9);
    transition: background-color .2s;
}

.pdk_troubleshooting__switch__track::after {
    content: "";
    display: block;
    width: 22px;
    height: 22px;
    border-radius: 50%;
    background: white;
    box-shadow: 0 1px 4px rgba(0, 0, 0, .2);
    transition: transform .2s;
}

.pdk_troubleshooting__switch input:checked + .pdk_troubleshooting__switch__track {
    background: var(--rd-action, #ff2181);
}

.pdk_troubleshooting__switch input:checked + .pdk_troubleshooting__switch__track::after {
    transform: translateX(18px);
}
`;
