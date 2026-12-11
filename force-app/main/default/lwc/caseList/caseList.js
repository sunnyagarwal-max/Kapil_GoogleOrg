import { LightningElement, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import LightningConfirm from 'lightning/confirm';
import getCases from '@salesforce/apex/CaseListController.getCases';
import deleteCase from '@salesforce/apex/CaseListController.deleteCase';
import { reduceError, recordUrl, totalPagesFor } from 'c/listUtils';

// Datatable column fieldName -> sort key understood by CaseListService.
// Owner is not sortable: Case.Owner can be a User or a Queue, and SOQL cannot sort on it.
const SORT_KEYS = {
    recordUrl: 'caseNumber',
    subject: 'subject',
    status: 'status',
    priority: 'priority',
    origin: 'origin',
    accountUrl: 'accountName',
    contactUrl: 'contactName',
    createdDate: 'createdDate'
};

const COLUMNS = [
    {
        label: 'Case Number',
        fieldName: 'recordUrl',
        type: 'url',
        typeAttributes: { label: { fieldName: 'caseNumber' }, target: '_self' },
        sortable: true,
        initialWidth: 130
    },
    { label: 'Subject', fieldName: 'subject', sortable: true, wrapText: true },
    { label: 'Status', fieldName: 'status', sortable: true },
    { label: 'Priority', fieldName: 'priority', sortable: true },
    { label: 'Origin', fieldName: 'origin', sortable: true },
    {
        label: 'Account',
        fieldName: 'accountUrl',
        type: 'url',
        typeAttributes: { label: { fieldName: 'accountName' }, target: '_self' },
        sortable: true
    },
    {
        label: 'Contact',
        fieldName: 'contactUrl',
        type: 'url',
        typeAttributes: { label: { fieldName: 'contactName' }, target: '_self' },
        sortable: true
    },
    { label: 'Owner', fieldName: 'ownerName' },
    {
        label: 'Opened',
        fieldName: 'createdDate',
        type: 'date',
        typeAttributes: { year: 'numeric', month: 'short', day: '2-digit', hour: '2-digit', minute: '2-digit' },
        sortable: true
    },
    {
        type: 'action',
        typeAttributes: { rowActions: [{ label: 'Delete', name: 'delete' }] }
    }
];

export default class CaseList extends LightningElement {
    columns = COLUMNS;
    cases = [];
    searchKey = '';
    // Newest cases first by default.
    sortedBy = 'createdDate';
    sortDirection = 'desc';
    pageNumber = 1;
    pageSize = 10;
    totalRecords = 0;
    isLoading = true;
    errorMessage;

    wiredCasesResult;

    get sortKey() {
        return SORT_KEYS[this.sortedBy] || 'createdDate';
    }

    @wire(getCases, {
        searchKey: '$searchKey',
        sortBy: '$sortKey',
        sortDirection: '$sortDirection',
        pageNumber: '$pageNumber'
    })
    wiredCases(result) {
        this.wiredCasesResult = result;
        const { data, error } = result;
        if (data) {
            // Wired data is read-only, so build new row objects.
            this.cases = data.records.map((cs) => ({
                ...cs,
                recordUrl: recordUrl('Case', cs.id),
                accountUrl: recordUrl('Account', cs.accountId),
                contactUrl: recordUrl('Contact', cs.contactId)
            }));
            this.totalRecords = data.totalRecords;
            this.pageSize = data.pageSize;
            this.errorMessage = undefined;
            this.isLoading = false;
        } else if (error) {
            this.cases = [];
            this.totalRecords = 0;
            this.errorMessage = reduceError(error);
            this.isLoading = false;
        }
    }

    get hasCases() {
        return this.cases.length > 0;
    }

    get showEmptyState() {
        return !this.isLoading && !this.errorMessage && !this.hasCases;
    }

    handleSearch(event) {
        this.isLoading = true;
        this.pageNumber = 1;
        this.searchKey = event.detail.searchKey;
    }

    handleSort(event) {
        this.isLoading = true;
        this.sortedBy = event.detail.fieldName;
        this.sortDirection = event.detail.sortDirection;
        this.pageNumber = 1;
    }

    handlePrevious() {
        if (this.pageNumber > 1) {
            this.isLoading = true;
            this.pageNumber -= 1;
        }
    }

    handleNext() {
        if (this.pageNumber < totalPagesFor(this.totalRecords, this.pageSize)) {
            this.isLoading = true;
            this.pageNumber += 1;
        }
    }

    async handleRowAction(event) {
        const { action, row } = event.detail;
        if (action.name === 'delete') {
            await this.deleteRow(row);
        }
    }

    async deleteRow(row) {
        const confirmed = await LightningConfirm.open({
            message: `Delete case ${row.caseNumber}? This cannot be undone.`,
            variant: 'header',
            theme: 'warning',
            label: 'Delete Case'
        });
        if (!confirmed) {
            return;
        }

        this.isLoading = true;
        try {
            await deleteCase({ caseId: row.id });
            this.showToast('Success', `Case ${row.caseNumber} deleted`, 'success');
            // Step back a page if the last row on this page was deleted.
            if (this.cases.length === 1 && this.pageNumber > 1) {
                this.pageNumber -= 1;
            }
            await refreshApex(this.wiredCasesResult);
        } catch (error) {
            this.showToast('Error deleting case', reduceError(error), 'error');
        } finally {
            this.isLoading = false;
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}
