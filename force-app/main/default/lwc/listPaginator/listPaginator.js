import { LightningElement, api } from 'lwc';
import { totalPagesFor } from 'c/listUtils';

/**
 * Previous / Next footer. Fires `previous` and `next`; the parent owns the page number.
 */
export default class ListPaginator extends LightningElement {
    @api pageNumber = 1;
    @api pageSize = 10;
    @api totalRecords = 0;
    @api recordLabel = 'records';
    @api disabled = false;

    get totalPages() {
        return totalPagesFor(this.totalRecords, this.pageSize);
    }

    get isFirstPage() {
        return this.disabled || this.pageNumber <= 1;
    }

    get isLastPage() {
        return this.disabled || this.pageNumber >= this.totalPages;
    }

    get summary() {
        return `Page ${this.pageNumber} of ${this.totalPages} · ${this.totalRecords} ${this.recordLabel}`;
    }

    handlePrevious() {
        this.dispatchEvent(new CustomEvent('previous'));
    }

    handleNext() {
        this.dispatchEvent(new CustomEvent('next'));
    }
}
