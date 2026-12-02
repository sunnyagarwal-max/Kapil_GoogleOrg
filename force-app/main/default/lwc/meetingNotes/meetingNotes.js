import { LightningElement, track, wire } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getMeetingNotesTask from '@salesforce/apex/GoogleGeminiService.getMeetingNotesTask';
import getActiveUsers from '@salesforce/apex/GoogleGeminiService.getActiveUsers';
import updateMeetingTasks from '@salesforce/apex/GoogleGeminiService.updateMeetingTasks';
import getActiveUsersWithTokens from '@salesforce/apex/GoogleGeminiService.getActiveUsersWithTokens';
import USER_ID from '@salesforce/user/Id';
import USER_NAME from '@salesforce/schema/User.Name';
import { getRecord } from 'lightning/uiRecordApi';

export default class MeetingNotes extends LightningElement {
 @track selectedMeetingsList = [];
    @track reviewSearchKey = '';
    @track isLoading = false;
    @track selectedMeetingFilter = 'All Meetings';
    @track showBulkAssignMenu = false;  
    @track allUsers = [];
    currentUserId = USER_ID;
    @track currentUserName = '';
    @track userOptions = [];
    @track selectedUserFilter = 'All Users';
    @track activeUserIds = new Set();
    @track canViewAll = false;

    /**
     * @description Lifecycle hook that executes when the component is inserted into the DOM.
     * Serves as the entry point for data initialization, triggering the parallel loading 
     * of both the meeting task records and the dynamic user filter criteria.
     */
    connectedCallback() {
        this.loadTaskData();
        this.loadUserFilterOptions();
    }

    /**
     * @description Orchestrates the initialization of the User filter dropdown and security context.
     * 1. Invokes Apex to retrieve users with active Google tokens and current user permissions.
     * 2. Sets the 'canViewAll' flag which controls the visibility of global management filters.
     * 3. Determines the default filter value (defaults to 'All Users' for admins or the specific User ID for standard users).
     * 4. Populates the 'userOptions' array with formatted label/value pairs for the UI combobox.
     */
    loadUserFilterOptions() {
        getActiveUsersWithTokens()
            .then(result => {
                this.canViewAll = result.canViewAll;
                let options = [];

                if (this.canViewAll) {
                    options.push({ label: 'All Users', value: 'All Users' });
                    this.selectedUserFilter = 'All Users';
                } else {
                    this.selectedUserFilter = USER_ID;
                }

                result.users.forEach(user => {
                    options.push({ label: user.Name, value: user.Id });
                    this.activeUserIds.add(user.Id);
                });

                this.userOptions = options;
            })
            .catch(error => {
                console.error('Error loading user filter:', error);
            });
    }

    /**
     * @description Utility method to reset the UI state of all custom user search popovers.
     * 1. Iterates through the entire nested 'selectedMeetingsList' structure.
     * 2. Sets 'showUserResults' to false for every task.
     * 3. Resets the 'lookupClass' to the default (closed) SLDS dropdown state.
     * This is typically used to ensure a clean UI when clicking outside a lookup or 
     * when performing global actions.
     */
    closeAllLookups() {
        this.selectedMeetingsList = this.selectedMeetingsList.map(m => ({
            ...m,
            instances: m.instances.map(inst => ({
                ...inst,
                notesList: inst.notesList.map(t => ({
                    ...t,
                    showUserResults: false,
                    lookupClass: 'slds-combobox slds-dropdown-trigger slds-dropdown-trigger_click'
                }))
            }))
        }));
    }

    /**
     * @description Wire adapter that retrieves the current user's name from Salesforce.
     * 1. Captures the 'Name' field for the logged-in user to use as a default assignment label.
     * 2. Triggers an initial 'loadTaskData' call to ensure the UI has the user's name 
     * available before rendering the task assignment buttons.
     * @param {Object} result - Contains 'data' or 'error' from the uiRecordApi service.
     */
    @wire(getRecord, { recordId: USER_ID, fields: [USER_NAME] })
    wiredUser({ error, data }) {
        if (data) {
            this.currentUserName = data.fields.Name.value;   
            this.loadTaskData();
        } else if (error) {
            this.currentUserName = 'Assign To';
            console.error(error);
        }
    }

    /**
     * @description Communicates with Apex to retrieve a filtered list of active users.
     * 1. Calls 'getActiveUsers' with the provided search string.
     * 2. Updates the 'allUsers' tracked property with the results to refresh 
     * any open lookup or bulk-assign dropdowns.
     * @param {String} searchKey - The name or email fragment used to filter user records.
     */
    fetchUsers(searchKey) {
        getActiveUsers({ searchKey: searchKey })
            .then(result => { 
                this.allUsers = result;
            })
            .catch(error => {
                console.error('Error fetching users:', error);
            });
    }

    /**
     * @description Performs a hard reset of the component state and re-fetches data.
     * 1. Resets search keys and dropdown filters to their default values.
     * 2. Resets the user filter based on the current user's permissions (canViewAll).
     * 3. Programmatically unchecks the 'Select All' checkbox in the UI.
     * 4. Invokes 'loadTaskData' to pull the freshest records from the server.
     */
    handleRefresh() {
        this.reviewSearchKey = '';
        this.selectedMeetingFilter = 'All Meetings';
        
        this.selectedUserFilter = this.canViewAll ? 'All Users' : USER_ID;

        const selectAllCheckbox = this.template.querySelector('lightning-input[type="checkbox"]');
        if (selectAllCheckbox) {
            selectAllCheckbox.checked = false;
        }

        this.loadTaskData();
      }

    get userFilterOptions() {
        return this.userOptions;
    }

    /**
     * @description Updates the global user filter used to slice the meeting data.
     * 1. Captures the selected User ID (or 'All Users' string) from the filter combobox.
     * 2. This update automatically triggers the 'filteredReviewList' getter to 
     * re-calculate the visible tasks based on the new owner criteria.
     * @param {Event} event - The change event from the user filter lightning-combobox.
     */
    handleUserFilterChange(event) {
        this.selectedUserFilter = event.detail.value;
    }

    /**
     * @description Toggles the visibility of the Bulk Assignment dropdown menu.
     * 1. Stops event propagation to prevent triggering parent container click handlers.
     * 2. Toggles the 'showBulkAssignMenu' boolean to show/hide the popover.
     * 3. Resets the search key and performs an initial empty search to populate the 
     * user list with the most recent active users.
     * @param {Event} event - The click event from the 'Bulk Assign' button.
     */
    handleOpenBulkAssign(event) {
        event.stopPropagation();
        this.showBulkAssignMenu = !this.showBulkAssignMenu;
        this.userSearchKey = '';
        this.fetchUsers('');
    }

    /**
     * @description Applies a user assignment to all tasks currently selected in the UI.
     * 1. Retrieves the target User ID from the dropdown selection.
     * 2. Iterates through the entire hierarchical meeting list to find tasks where 'selected' is true.
     * 3. Updates the assignee name and ID for those tasks while maintaining reactivity.
     * 4. Closes the bulk assignment menu and provides a success notification.
     * @param {Event} event - The click event from the user selection in the bulk assign dropdown.
     */
    handleBulkAssignSelection(event) {
        const userId = event.currentTarget.dataset.userid;
        const user = this.allUsers.find(u => u.Id === userId);

        this.selectedMeetingsList = this.selectedMeetingsList.map(m => ({
            ...m,
            instances: m.instances.map(inst => ({
                ...inst,
                notesList: inst.notesList.map(t => {
                    if (t.selected) {
                        return { 
                            ...t, 
                            assignedUserName: user.Name, 
                            assignedUserId: userId,
                            currentRowSearchKey: ''
                        };
                    }
                    return t;
                })
            }))
        }));

        this.showBulkAssignMenu = false;
        this.showToast('Success', `Selected tasks assigned to ${user.Name}`, 'success');
    }

    /**
     * @description Toggles the visibility of the individual user lookup popover for a specific task.
     * 1. Stops event propagation to prevent unintended parent container clicks.
     * 2. Determines the current toggle state of the lookup for the specific task row.
     * 3. Updates the task's UI properties to show/hide the popover and apply the correct SLDS classes.
     * 4. If opening the lookup, triggers an initial fetch of active users.
     * @param {Event} event - The click event from the assignment button in a task row.
     */
    handleOpenLookup(event) {
        event.stopPropagation();
        const taskUid = event.target.dataset.uid;

        let currentTask;
        this.selectedMeetingsList.forEach(m => {
            const found = m.instances[0].notesList.find(t => t.uid === taskUid);
            if (found) currentTask = found;
        });

        const isCurrentlyOpen = currentTask ? currentTask.showUserResults : false;
        const newState = !isCurrentlyOpen;

        this.updateTaskInList(taskUid, { 
            currentRowSearchKey: '', 
            showUserResults: newState,
            lookupClass: newState 
                ? 'slds-combobox slds-dropdown-trigger slds-dropdown-trigger_click slds-is-open' 
                : 'slds-combobox slds-dropdown-trigger slds-dropdown-trigger_click' 
        });

        if (newState) {
            this.fetchUsers(''); 
        }
    }

    /**
     * @description Orchestrates the "search-as-you-type" functionality for the custom user lookup.
     * 1. Captures the current task UID and the text entered into the search input.
     * 2. Updates the local UI state (currentRowSearchKey) to maintain field reactivity.
     * 3. Implements a 300ms debounce logic using 'delayTimeout' to prevent redundant Apex 
     * callouts on every keystroke, improving performance and reducing server load.
     * @param {Event} event - The input change event from the user search text field.
     */
    handleUserSearch(event) {
        const taskUid = event.target.dataset.uid;
        const searchVal = event.target.value;

        this.updateTaskInList(taskUid, { currentRowSearchKey: searchVal });

        window.clearTimeout(this.delayTimeout);
        this.delayTimeout = setTimeout(() => {
            this.fetchUsers(searchVal);
        }, 300);
    }

    /**
     * @description Handles the selection of a user from the search results popover.
     * 1. Extracts the selected User ID and Task UID from the event's data attributes.
     * 2. Finds the corresponding user record from the local 'allUsers' list to get the display name.
     * 3. Updates the specific task with the new assignee details and resets the lookup UI 
     * state (closes the popover and clears the search key).
     * @param {Event} event - The click event from the user selection list item.
     */
    handleAssignUser(event) {
        const userId = event.currentTarget.dataset.userid;
        const taskUid = event.currentTarget.dataset.taskuid;
        const user = this.allUsers.find(u => u.Id === userId);

        this.updateTaskInList(taskUid, { 
            assignedUserName: user.Name, 
            assignedUserId: userId, 
            currentRowSearchKey: '', 
            showUserResults: false, 
            lookupClass: 'slds-combobox slds-dropdown-trigger slds-dropdown-trigger_click' 
        });
    }

    /**
     * @description Updates a specific task's properties within the nested data structure.
     * 1. Uses the 'map' function to ensure immutability and trigger LWC reactivity.
     * 2. Identifies the target task by its unique ID (uid) and merges the new properties.
     * 3. Automatically closes any other open user lookup popovers if 'showUserResults' is being enabled for a specific task.
     * @param {String} taskUid - The unique identifier of the task to be updated.
     * @param {Object} updatedProps - A subset of task properties to be merged (e.g., { showUserResults: true }).
     */
    updateTaskInList(taskUid, updatedProps) {
        this.selectedMeetingsList = this.selectedMeetingsList.map(m => ({
            ...m,
            instances: m.instances.map(inst => ({
                ...inst,
                notesList: inst.notesList.map(t => {
                    if (t.uid === taskUid) {
                        return { ...t, ...updatedProps };
                    }
                    if(updatedProps.showUserResults) {
                        return { ...t, showUserResults: false, lookupClass: 'slds-combobox slds-dropdown-trigger slds-dropdown-trigger_click' };
                    }
                    return t;
                })
            }))
        }));
    }

    /**
     * @description Core data initialization method. 
     * 1. Invokes the Apex 'getMeetingNotesTask' method to retrieve raw meeting and task records.
     * 2. Transforms the flat list of records into a structured, grouped hierarchy (Meeting -> Configuration -> Tasks).
     * 3. Calculates UI-specific metadata like formatted dates and initial toggle states.
     * 4. Updates the reactive 'selectedMeetingsList' property to trigger DOM rendering.
     */
    loadTaskData() {
        this.isLoading = true;
        getMeetingNotesTask()
            .then(result => {
                const groupedData = result.reduce((acc, note) => {
                    const configId = note.Meeting_Configuration__c;
                    const configName = note.Meeting_Configuration__r.Name;
                    const configOwnerId = note.Meeting_Configuration__r.OwnerId;

                    if (!acc[configId]) {
                        acc[configId] = {
                            id: configId,
                            summary: configName,
                            ownerId: configOwnerId,
                            isExpanded: true,
                            toggleIcon: 'utility:chevrondown',
                            allTasks: []
                        };
                    }

                    if (note.MeetingTask__r) {
                        const noteTasks = note.MeetingTask__r.map(task => {
                            const hasAssignment = task.Assigned_To__r && task.Assigned_To__r.Name;
                            const userName = hasAssignment 
                                                ? task.Assigned_To__r.Name 
                                                : (this.currentUserName ? this.currentUserName : 'Assign To');
                            const assignedId = task.Assigned_To__c || this.currentUserId;
                            let formattedDate = '';
                                    if (task.Meeting_Note_s_Date__c) {
                                        const dateObj = new Date(task.Meeting_Note_s_Date__c);
                                        formattedDate = dateObj.toLocaleDateString('en-US', {
                                            month: 'short',
                                            day: 'numeric',
                                            year: 'numeric'
                                        });
                                    }
                            return {
                                uid: task.Name,
                                text: task.Task_Description__c,
                                selected: false,
                                isNotSelected: true,
                                date: formattedDate,
                                dbId: task.Id,
                                isEditing: false,
                                assignedUserName: userName,
                                assignedUserId: assignedId,
                                showUserResults: false
                            };
                        });
                        acc[configId].allTasks.push(...noteTasks);
                    }
                    return acc;
                }, {});

                this.selectedMeetingsList = Object.values(groupedData).map(group => {
                    return {
                        ...group,
                        notesCount: group.allTasks.length,
                        instances: [{ notesList: group.allTasks }]
                    };
                });
            })
            .catch(error => {  
                this.showToast('Error', 'Failed to group tasks by configuration', 'error');
            })
            .finally(() => { this.isLoading = false; });
        }

        get isAllSelected() {
            return this.selectedMeetingsList.every(m => 
                m.instances[0].notesList.every(task => task.selected)
            );
        }

        getSelectedTaskIds() {
            const selectedIds = [];
            this.selectedMeetingsList.forEach(m => {
                m.instances[0].notesList.forEach(task => {
                    if (task.selected) {
                        selectedIds.push(task.dbId);
                    }
                });
            });
            return selectedIds;
        }

        // SINGLE ACTIONS
        handleIndividualReject(event) {
            const taskId = event.target.dataset.uid;
            const noteId = event.target.dataset.meetingid;
            const meeting = this.selectedMeetingsList.find(m => m.id === noteId);
            const task = meeting?.instances[0].notesList.find(t => t.uid === taskId);
            
            this.processAction([task], 'Rejected');
        }

        // BULK ACTIONS
        handleBulkReject() {
            const selectedTasks = [];
            this.selectedMeetingsList.forEach(m => {
                m.instances[0].notesList.forEach(t => {
                    if (t.selected) selectedTasks.push(t);
                });
            });
            this.processAction(selectedTasks, 'Rejected');
        }

        handleBulkApprove() {
            const selectedIds = this.getSelectedTaskIds();
            this.processAction(selectedIds, 'Approved');
        }
 
        /**
         * @description Orchestrates the server-side update of task records.
         * Maps local UI objects to the Data Transfer Object (DTO) required by Apex.
         * On success, filters the processed tasks out of the local list for immediate visual feedback.
         * @param {Array} taskObjects - List of local task objects to be updated.
         * @param {String} status - The target status (e.g., 'Approved', 'Rejected').
         */
        async processAction(ids, status) {
            if (!ids || ids.length === 0) return;

            this.isLoading = true;
            try {
                this.showToast('Success', `${ids.length} Task(s) ${status} successfully.`, 'success');
            } catch (error) {
                this.showToast('Error', 'Failed to update tasks.', 'error');
            } finally {
                this.isLoading = false;
            }
        }

        /**
         * @description Handles individual task selection (checkbox toggle).
         * Updates the 'isNotSelected' helper property to manage button enablement.
         * @param {Event} event - The change event from the checkbox input.
         */
        handleStepSelection(event) {
            const taskId = event.target.dataset.uid;       
            const noteId = event.target.dataset.meetingid; 
            const isChecked = event.target.checked;

            this.selectedMeetingsList = this.selectedMeetingsList.map(meeting => {
                if (meeting.id === noteId) {
                    const updatedNotesList = meeting.instances[0].notesList.map(task => {
                        if (task.uid === taskId) {
                            return { ...task, 
                            selected: isChecked,
                            isNotSelected: !isChecked };
                        }
                        return task;
                    });

                    return {
                        ...meeting,
                        instances: [{
                            ...meeting.instances[0],
                            notesList: updatedNotesList
                        }]
                    };
                }
                return meeting;
            });
        }

        /**
         * @description Toggles the expansion state of a specific meeting group.
         * Controls which tasks are visible and updates the chevron icon orientation.
         * @param {Event} event - The click event from the meeting header.
         */
        toggleNotesVisibility(event) {
            const noteId = event.currentTarget.dataset.id;
            this.selectedMeetingsList = this.selectedMeetingsList.map(m => {
                if (m.id === noteId) {
                    const expanded = !m.isExpanded;
                    return { 
                        ...m, 
                        isExpanded: expanded, 
                        toggleIcon: expanded ? 'utility:chevrondown' : 'utility:chevronright' 
                    };
                }
                return m;
            });
        }

        /**
         * @description Getter to generate options for the 'Meeting Name' filter combobox.
         * Extracts unique meeting summaries from the current data set.
         * @returns {Array} List of label/value objects for the combobox.
         */       
        get meetingOptions() {
            const options = [{ label: 'All Meetings', value: 'All Meetings' }];
            
            const uniqueMeetingNames = [...new Set(this.selectedMeetingsList.map(m => m.summary))];
            
            uniqueMeetingNames.forEach(name => {
                options.push({ label: name, value: name });
            });
            
            return options;
        }

        /**
         * @description Updates the reactive search key for the task review list.
         * @param {Event} event - The input event from the search bar.
         */
        handleReviewSearch(event) {
            this.reviewSearchKey = event.target.value;
        }
  
        /**
         * @description Updates the selected meeting filter value.
         * @param {Event} event - The change event from the meeting filter combobox.
         */
        handleMeetingFilterChange(event) {
            this.selectedMeetingFilter = event.detail.value;
        }

    /**
     * @description Dynamically filters the 'selectedMeetingsList' based on meeting name, 
     * user/owner, and search key. This getter is used by the template to render 
     * only matching records.
     * @returns {Array} A filtered and deeply cloned list of meetings and tasks.
     */
    get filteredReviewList() {
        let filteredList = this.selectedMeetingsList;
        const search = this.reviewSearchKey ? this.reviewSearchKey.toLowerCase() : '';

        return filteredList.reduce((acc, meeting) => {
            const userMatch = (this.selectedUserFilter === 'All Users' || 
                        (meeting.ownerId && meeting.ownerId === this.selectedUserFilter));

            const meetingDropdownMatch = (this.selectedMeetingFilter === 'All Meetings' || 
                                        meeting.summary === this.selectedMeetingFilter);

            const filteredTasks = meeting.instances[0].notesList.filter(task => {
                return !search || task.text.toLowerCase().includes(search);
            });

            if (userMatch && meetingDropdownMatch && filteredTasks.length > 0) {
                const meetingCopy = { 
                    ...meeting,
                    notesCount: filteredTasks.length,
                    instances: [{
                        ...meeting.instances[0],
                        notesList: filteredTasks
                    }]
                };
                acc.push(meetingCopy);
            }
            
            return acc;
        }, []);
    }

    /**
     * @description Utility method to dispatch standardized Toast notifications to the UI.
     * @param {String} title - The title of the toast.
     * @param {String} message - The body text of the toast.
     * @param {String} variant - The theme (info, success, warning, error).
     */
    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }

    /**
     * @description Toggles the 'isEditing' state of a task row. 
     * Stores 'originalText' when opening to allow for reverting changes on cancel.
     * @param {Event} event - The click event containing task and meeting metadata.
     */
    toggleStepEdit(event) {
    const taskId = event.target.dataset.uid;
    const noteId = event.target.dataset.meetingid;

    this.selectedMeetingsList = this.selectedMeetingsList.map(m => {
        if (m.id === noteId) {
            const updatedNotesList = m.instances[0].notesList.map(task => {
                if (task.uid === taskId) {
                    const isOpeningEdit = !task.isEditing;
                    
                    return { 
                        ...task, 
                        isEditing: isOpeningEdit,
                        originalText: isOpeningEdit ? task.text : task.originalText,
                        text: !isOpeningEdit ? task.originalText : task.text
                    };
                }
                return task;
            });
            return { ...m, instances: [{ ...m.instances[0], notesList: updatedNotesList }] };
        }
        return m;
    });
    }

    /**
     * @description Finalizes the local edit of a task row without sending to the server.
     * Updates the 'originalText' to the new text to commit the local change.
     * @param {Event} event - The click event from the 'Check' icon.
     */
    handleSaveTask(event) {
    const taskId = event.target.dataset.uid;
    const noteId = event.target.dataset.meetingid;

    this.selectedMeetingsList = this.selectedMeetingsList.map(m => {
        if (m.id === noteId) {
            const updatedNotesList = m.instances[0].notesList.map(task => {
                if (task.uid === taskId) {
                    return { 
                        ...task, 
                        isEditing: false, 
                        originalText: task.text 
                    };
                }
                return task;
            });
            return { ...m, instances: [{ ...m.instances[0], notesList: updatedNotesList }] };
        }
        return m;
    });
    }

    /**
     * @description Updates the 'text' property of a task in the local state as the user types.
     * @param {Event} event - The change event from the lightning-textarea.
     */
    handleStepTextChange(event) {
        const taskId = event.target.dataset.uid;
        const noteId = event.target.dataset.meetingid;
        const newText = event.target.value;

        this.selectedMeetingsList = this.selectedMeetingsList.map(m => {
            if (m.id === noteId) {
                m.instances[0].notesList = m.instances[0].notesList.map(task => {
                    if (task.uid === taskId) {
                        return { ...task, text: newText };
                    }
                    return task;
                });
            }
            return { ...m };
        });
    }

    /**
     * @description Validates assignment and triggers the approval process for a single task row.
     * @param {Event} event - The click event from the row's 'Approve' button.
     */
    handleIndividualApprove(event) {
       const taskId = event.target.dataset.uid;
        const noteId = event.target.dataset.meetingid;
        const meeting = this.selectedMeetingsList.find(m => m.id === noteId);
        const task = meeting?.instances[0].notesList.find(t => t.uid === taskId);

        if (!task?.assignedUserId) {
            this.showToast('Validation Error', 'Please assign a valid user.', 'error');
            return;
        }
        this.processAction([task], 'Approved');

        this.showToast('Success', `Task ${taskId} approved successfully.`, 'success');
        this.toggleStepEdit(event);
    }

    /**
     * @description Computed property to determine if bulk action buttons should be disabled.
     * Returns true if no tasks are currently checked.
     */
    get isBulkActionDisabled() {
        return !this.selectedMeetingsList.some(m => 
            m.instances[0].notesList.some(task => task.selected)
        );
    }

    /**
     * @description Sets the 'selected' status of every task in the list to match the global checkbox.
     * @param {Event} event - The change event from the header checkbox.
     */
    handleSelectAllTasks(event) {
        const isChecked = event.target.checked;
        this.selectedMeetingsList = this.selectedMeetingsList.map(m => {
            m.instances[0].notesList = m.instances[0].notesList.map(task => {
                return { ...task, 
                        selected: isChecked,
                        isNotSelected: !isChecked };
            });
            return { ...m };
        });
    }

    /**
     * @description Orchestrates the bulk approval process for all selected tasks.
     * Iterates through the nested meeting structure to collect selected tasks, 
     * validates that every selected task has an assigned user, and triggers 
     * the server-side update.
     */  
    handleBulkApprove() {
        const selectedTasks = [];
        let hasUnassigned = false;

        this.selectedMeetingsList.forEach(m => {
            m.instances[0].notesList.forEach(t => {
                if (t.selected) {
                    if (!t.assignedUserId) hasUnassigned = true;
                    selectedTasks.push(t);
                }
            });
        });

        if (hasUnassigned) {
            this.showToast('Validation Error', 'All selected tasks must have an assignee.', 'error');
            return;
        }
        this.processAction(selectedTasks, 'Approved');
    }

    /**
     * @description Orchestrates the server-side update of task records.
     * Maps local UI objects to the DTO required by Apex and updates the local list on success.
     * @param {Array} taskObjects - List of local task objects to be processed.
     * @param {String} status - The new status to apply (Approved/Rejected).
     */
    async processAction(taskObjects, status) {
    if (!taskObjects || taskObjects.length === 0) return;

    this.isLoading = true;

    const recordsToUpdate = taskObjects.map(task => {
        return {
            Id: task.dbId,
            AssignedTo: task.assignedUserId,
            Status: status,
            Task_Description: task.text
        };
    });

    try {
        await updateMeetingTasks({ taskDataList: recordsToUpdate });
        
        this.showToast('Success', `${taskObjects.length} Task(s) ${status} successfully.`, 'success');
        
        const processedIds = new Set(taskObjects.map(t => t.uid));

        this.selectedMeetingsList = this.selectedMeetingsList.map(m => {
            const updatedTasks = m.instances[0].notesList.filter(t => !processedIds.has(t.uid));
            return {
                ...m,
                notesCount: updatedTasks.length,
                instances: [{ ...m.instances[0], notesList: updatedTasks }]
            };
        }).filter(m => m.notesCount > 0);

    } catch (error) {
        this.showToast('Error', 'Failed to update tasks: ' + (error.body ? error.body.message : error.message), 'error');
    } finally {
        this.isLoading = false;
    }
    }
}