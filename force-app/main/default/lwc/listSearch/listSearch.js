import { LightningElement, api } from 'lwc';

/**
 * Debounced search box. Fires `search` with detail { searchKey } once the user stops typing.
 */
export default class ListSearch extends LightningElement {
    @api label = 'Search';
    @api placeholder = '';
    @api delay = 300;

    lastSearchKey = '';
    searchTimeout;

    disconnectedCallback() {
        clearTimeout(this.searchTimeout);
    }

    handleChange(event) {
        const value = (event.target.value || '').trim();
        clearTimeout(this.searchTimeout);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.searchTimeout = setTimeout(() => {
            if (value !== this.lastSearchKey) {
                this.lastSearchKey = value;
                this.dispatchEvent(new CustomEvent('search', { detail: { searchKey: value } }));
            }
        }, this.delay);
    }
}
