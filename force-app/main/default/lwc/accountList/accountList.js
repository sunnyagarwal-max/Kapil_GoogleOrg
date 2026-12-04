import { LightningElement, wire, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getAccounts from '@salesforce/apex/AccountListController.getAccounts';
import getTotalAccounts from '@salesforce/apex/AccountListController.getTotalAccounts';
import deleteAccount from '@salesforce/apex/AccountListController.deleteAccount';

const COLUMNS = [
    {
        label: 'Account Name',
        fieldName: 'recordUrl',
        type: 'url',
        typeAttributes: { label: { fieldName: 'name' }, target: '_blank' },
        sortable: true
    },
    { label: 'Industry', fieldName: 'industry', sortable: true },
    { label: 'Phone', fieldName: 'Phone', type: 'phone' },
    { label: 'Owner', fieldName: 'ownerName' },
    { label: 'Revenue (K)', fieldName: 'revenueInK', type: 'currency' },
    { label: 'Contacts', fieldName: 'contactCount', type: 'number' },
    { label: 'Open Opportunities', fieldName: 'openOpportunityCount', type: 'number' },
    {
        type: 'action',
        typeAttributes: { rowActions: [{ label: 'Delete', name: 'delete' }] }
    }
];

export default class AccountList extends LightningElement {
    @track accounts = [];
    columns = COLUMNS;
    searchKey = '';
    sortBy = 'Name';
    sortDirection = 'asc';
    pageNumber = 1;
    pageSize = 10;
    totalRecords = 0;
    isLoading = true;
    isMobile = false;
    error;
    wiredAccountsResult;

    connectedCallback() {
        window.addEventListener('resize', this.handleResize.bind(this));
    }

    handleResize() {
        this.isMobile = window.innerWidth < 768;
    }

    @wire(getAccounts, {
        searchKey: '$searchKey',
        sortBy: '$sortBy',
        sortDirection: '$sortDirection',
        pageNumber: '$pageNumber'
    })
    wiredAccounts(result) {
        this.wiredAccountsResult = result;
        const { data, error } = result;
        if (data) {
            data.forEach((acc) => {
                acc.recordUrl = '/lightning/r/Account/' + acc.id + '/view';
            });
            this.accounts = data;
            this.isLoading = false;
            console.log('accounts', JSON.stringify(data));
        } else if (error) {
            this.error = error;
        }
    }

    @wire(getTotalAccounts, { searchKey: '$searchKey' })
    wiredTotal({ data }) {
        if (data) {
            this.totalRecords = data;
        }
    }

    get totalPages() {
        return Math.ceil(this.totalRecords / this.pageSize);
    }

    get isFirstPage() {
        return this.pageNumber == 1;
    }

    get isLastPage() {
        return this.pageNumber > this.totalPages;
    }

    handleSearch(event) {
        this.searchKey = event.target.value;
    }

    handleSort(event) {
        this.sortBy = event.detail.fieldName;
        this.sortDirection = event.detail.sortDirection;
    }

    handlePrevious() {
        this.pageNumber--;
    }

    handleNext() {
        this.pageNumber++;
    }

    handleRowAction(event) {
        const action = event.detail.action;
        const row = event.detail.row;

        if (action.name === 'delete') {
            this.isLoading = true;
            deleteAccount({ accountId: row.id })
                .then(() => {
                    this.dispatchEvent(
                        new ShowToastEvent({
                            title: 'Success',
                            message: 'Account deleted',
                            variant: 'success'
                        })
                    );
                })
                .catch((error) => {
                    this.dispatchEvent(
                        new ShowToastEvent({
                            title: 'Error',
                            message: error.body.message,
                            variant: error
                        })
                    );
                });
        }
    }
}
