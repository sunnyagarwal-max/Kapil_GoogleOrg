import { LightningElement, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import LightningConfirm from 'lightning/confirm';
import getContacts from '@salesforce/apex/ContactListController.getContacts';
import deleteContact from '@salesforce/apex/ContactListController.deleteContact';

const SEARCH_DELAY_MS = 300;

// Datatable column fieldName -> sort key understood by ContactListController.
const SORT_KEYS = {
    recordUrl: 'name',
    email: 'email',
    phone: 'phone',
    title: 'title',
    accountUrl: 'accountName',
    ownerName: 'ownerName'
};

const COLUMNS = [
    {
        label: 'Name',
        fieldName: 'recordUrl',
        type: 'url',
        typeAttributes: { label: { fieldName: 'name' }, target: '_self' },
        sortable: true
    },
    { label: 'Title', fieldName: 'title', sortable: true },
    { label: 'Email', fieldName: 'email', type: 'email', sortable: true },
    { label: 'Phone', fieldName: 'phone', type: 'phone', sortable: true },
    {
        label: 'Account',
        fieldName: 'accountUrl',
        type: 'url',
        typeAttributes: { label: { fieldName: 'accountName' }, target: '_self' },
        sortable: true
    },
    { label: 'Owner', fieldName: 'ownerName', sortable: true },
    {
        type: 'action',
        typeAttributes: { rowActions: [{ label: 'Delete', name: 'delete' }] }
    }
];

export default class ContactList extends LightningElement {
    columns = COLUMNS;
    contacts = [];
    searchKey = '';
    sortedBy = 'recordUrl';
    sortDirection = 'asc';
    pageNumber = 1;
    pageSize = 10;
    totalRecords = 0;
    isLoading = true;
    errorMessage;

    wiredContactsResult;
    searchTimeout;

    get sortKey() {
        return SORT_KEYS[this.sortedBy] || 'name';
    }

    @wire(getContacts, {
        searchKey: '$searchKey',
        sortBy: '$sortKey',
        sortDirection: '$sortDirection',
        pageNumber: '$pageNumber'
    })
    wiredContacts(result) {
        this.wiredContactsResult = result;
        const { data, error } = result;
        if (data) {
            // Wired data is read-only, so build new row objects.
            this.contacts = data.records.map((con) => ({
                ...con,
                recordUrl: `/lightning/r/Contact/${con.id}/view`,
                accountUrl: con.accountId ? `/lightning/r/Account/${con.accountId}/view` : null
            }));
            this.totalRecords = data.totalRecords;
            this.pageSize = data.pageSize;
            this.errorMessage = undefined;
            this.isLoading = false;
        } else if (error) {
            this.contacts = [];
            this.totalRecords = 0;
            this.errorMessage = this.reduceError(error);
            this.isLoading = false;
        }
    }

    disconnectedCallback() {
        clearTimeout(this.searchTimeout);
    }

    get hasContacts() {
        return this.contacts.length > 0;
    }

    get showEmptyState() {
        return !this.isLoading && !this.errorMessage && !this.hasContacts;
    }

    get totalPages() {
        return Math.max(1, Math.ceil(this.totalRecords / this.pageSize));
    }

    get isFirstPage() {
        return this.pageNumber <= 1 || this.isLoading;
    }

    get isLastPage() {
        return this.pageNumber >= this.totalPages || this.isLoading;
    }

    handleSearch(event) {
        const value = event.target.value;
        clearTimeout(this.searchTimeout);
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        this.searchTimeout = setTimeout(() => {
            if (value !== this.searchKey) {
                this.isLoading = true;
                this.pageNumber = 1;
                this.searchKey = value;
            }
        }, SEARCH_DELAY_MS);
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
        if (this.pageNumber < this.totalPages) {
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
            message: `Delete contact "${row.name}"? This cannot be undone.`,
            variant: 'header',
            theme: 'warning',
            label: 'Delete Contact'
        });
        if (!confirmed) {
            return;
        }

        this.isLoading = true;
        try {
            await deleteContact({ contactId: row.id });
            this.showToast('Success', `Contact "${row.name}" deleted`, 'success');
            // Step back a page if the last row on this page was deleted.
            if (this.contacts.length === 1 && this.pageNumber > 1) {
                this.pageNumber -= 1;
            }
            await refreshApex(this.wiredContactsResult);
        } catch (error) {
            this.showToast('Error deleting contact', this.reduceError(error), 'error');
        } finally {
            this.isLoading = false;
        }
    }

    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    reduceError(error) {
        if (Array.isArray(error?.body)) {
            return error.body.map((e) => e.message).join(', ');
        }
        return error?.body?.message || error?.message || 'Unknown error';
    }
}
