import { LightningElement, track } from 'lwc';
import getAuthUrl from '@salesforce/apex/GoogleAuth.getAuthUrl';
import isUserAuthenticated from '@salesforce/apex/GoogleAuth.isUserAuthenticated';
import getMyMeetings from '@salesforce/apex/GoogleCalendarService.getMyMeetings';
import requestAccessToken from '@salesforce/apex/GoogleAuth.requestAccessToken';
import getAuthenticatedEmail from '@salesforce/apex/GoogleAuth.getAuthenticatedEmail';
import syncMeetingsToDb from '@salesforce/apex/GoogleCalendarService.syncMeetingsToDb';
import logoutUser from '@salesforce/apex/GoogleAuth.logoutUser';
import GOOGLE_ICON from '@salesforce/resourceUrl/GoogleIcon';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';

export default class MeetingConfiguration extends LightningElement {

    @track showAuthStep = true;
    @track showMeetingStep = false;
    @track isAuthenticated = false;
    @track isLoading = false;
    @track meetings = [];
    @track groupedMeetings = [];
    @track filteredMeetings = [];
    selectedMeetingIds = new Set(); 
    @track userEmail = '';
    @track showFuture = true;
    @track showPast = false;
    @track searchKey = '';
    @track selectAll = false;
    @track allowGeminiNotes = false;
    googleIconUrl = GOOGLE_ICON;
    isInitialLoad = true;

    /**
     * Initializes component by checking OAuth callback parameters 
     * and existing authentication status.
     */
    connectedCallback() {
        this.handleOAuthCallback();
        this.checkAuthStatus();
    }

    /**
     * Getter to control the 'Next' button state based on authentication.
     */
    get isNextDisabled() {
        return !this.isAuthenticated;
    }

    /**
     * Processes the URL 'code' parameter after Google redirect 
     * to exchange it for an access token.
     */
    handleOAuthCallback() {
        const params = new URLSearchParams(window.location.search);
        const code = params.get('code');

        if (code) {
            this.isLoading = true;
            requestAccessToken({ code })
                .then(() => {
                    this.isAuthenticated = true;
                    window.history.replaceState({}, document.title, window.location.pathname);
                    this.goToStep2();
                })
                .catch(error => {
                    this.showToast('Error', 'Auth failed', 'error');
                })
                .finally(() => { this.isLoading = false; });
        }
    }

    /**
     * Initiates Google OAuth flow by fetching and redirecting to the auth URL.
     */
    handleGoogleAuth() {
        getAuthUrl()
            .then(url => window.location.href = url)
            .catch(error => {
                this.showToast('Error', 'Failed to start Google authentication', 'error');
            });
    }

    /**
     * Logs the user out, clears local session state, and resets UI to Auth step.
     */
    handleLogout() {
        this.isLoading = true;

        logoutUser()
            .then(() => {
                this.isAuthenticated = false;
                this.showAuthStep = true;
                this.showMeetingStep = false;
                this.userEmail = '';
                
                window.history.replaceState({}, document.title, window.location.pathname);

                this.showToast('Success', 'Logged out successfully', 'success');
            })
            .catch(error => {
                this.showToast('Error', 'Failed to logout properly', 'error');
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    /**
     * Checks if the current user session is already authenticated with Google.
     */
    checkAuthStatus() {
        isUserAuthenticated()
            .then(isAuth => {
                this.isAuthenticated = isAuth;
                if (isAuth) this.goToStep2();
            })
            .catch(() => {
                this.isAuthenticated = false;
            });
    }

    /**
     * Navigation helper to transition UI to the meeting selection step.
     */
    goToStep2() {
        this.showAuthStep = false;
        this.showMeetingStep = true;
        this.loadUserEmail();
        this.loadMeetings();
    }

    /**
     * Fetches the email address associated with the authenticated Google account.
     */
    loadUserEmail() {
        getAuthenticatedEmail()
            .then(email => { this.userEmail = email || 'Connected User'; })
            .catch(() => { this.userEmail = 'Connected User'; });
    }

    /**
     * Fetches meeting events from Google Calendar based on past/future filters.
     */
    loadMeetings() {
        this.isLoading = true;
        this.selectAll = false;

        getMyMeetings({
            includeFuture: this.showFuture,
            includePast: this.showPast
        })
        .then(data => {  
            const startOfToday = new Date();
            startOfToday.setHours(0, 0, 0, 0);

            this.meetings = data.map(m => {
                const start = new Date(m.startDateTime);
                const end = new Date(m.endDateTime);
                const durationMin = Math.max(1, Math.round((end - start) / 60000));
                const isHistoricalPast = start < startOfToday;

                return {
                    ...m,
                    duration: durationMin + ' mins',
                    isPast: isHistoricalPast,
                    // displayPastLabel: isPastMeeting && this.showPast,
                    attendeeCount: m.attendeeCount || 0,
                    seriesId: m.recurringEventId || null,
                    dayOfWeek: start.toLocaleDateString('en-US', { weekday: 'long' })
                };
            });

            this.groupMeetings();
        })
        .catch(error => {
            console.log('error ', error);
            this.showToast('Error', 'Failed to load meetings', 'error');
        })
        .finally(() => {
            this.isLoading = false;
        });
    }

    /**
     * Groups individual meeting instances by their Summary (title) 
     * and identifies recurring patterns.
     */
    groupMeetings() {
        const map = {};

        const existingStateMap = new Map(
            this.groupedMeetings.map(m => [m.id, m])
        );

        this.meetings.forEach(m => {
            const key = (m.summary || 'Untitled').trim();
            if (!map[key]) map[key] = [];
            map[key].push(m);
        });

        this.groupedMeetings = Object.keys(map).map(name => {
            const group = map[name];
            const first = group[0];
            const isRecurring = group.length > 1;

            const prevState = existingStateMap.get(first.id);

            if (!prevState && first.selected === true) {
                this.selectedMeetingIds.add(first.id);
            }
            
            const isSelected = this.selectedMeetingIds.has(first.id);

            const timeString = new Date(first.startDateTime).toLocaleTimeString('en-US', {
                hour: 'numeric', minute: '2-digit', hour12: true
            });

            const isFrequent = prevState ? prevState.isFrequent : (first.isFrequent === true);
            const startDate = prevState ? prevState.startDate : (first.startDate || this.todayDate);
            const endDate = prevState ? prevState.endDate : (first.endDate || '');

            let recurrenceLabel = '';
            if (isRecurring) {
                const uniqueDays = [...new Set(group.map(m => new Date(m.startDateTime).getDay()))];
                const isWeekdays = uniqueDays.every(day => day >= 1 && day <= 5) && uniqueDays.length >= 4;
                const isDaily = uniqueDays.length >= 6;

                if (isDaily) recurrenceLabel = `Daily at ${timeString}`;
                else if (isWeekdays) recurrenceLabel = `Weekdays at ${timeString}`;
                else {
                    const dayName = new Date(first.startDateTime).toLocaleDateString('en-US', { weekday: 'long' });
                    recurrenceLabel = `Weekly on ${dayName} · ${timeString}`;
                }
            } else {
                const datePart = new Date(first.startDateTime).toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
                recurrenceLabel = `${datePart} · ${timeString}`;
            }

            const isStatusActive = isSelected; 

            return {
                ...first,
                id: first.id,
                summary: name,
                isRecurring: isRecurring,
                isFrequent: isFrequent, 
                startDate: startDate,
                endDate: endDate,
                shouldShowPastLabel: first.isPast && this.showPast,
                isAlreadyInDatabase: first.selected === true,
                selected: isSelected,
                statusClass: isSelected ? 'slds-badge slds-theme_success' : 'slds-badge',
                rowClass: isSelected ? 'meeting-row active-meeting' : 'meeting-row',
                showDateRange: isSelected && isFrequent,
                actionLabel: isSelected ? 'Active' : 'Inactive',
                formattedRecurrence: recurrenceLabel,
                attendeeCount: first.attendeeCount,
                duration: first.duration,
                organizerEmail: first.organizer,
                attendeeEmails: first.attendeeEmails
            };
        });

        this.isInitialLoad = false;
        this.applyFilters();
    }

    /**
     * Filters the grouped meeting list based on the search key.
     */
    applyFilters() {
        const key = this.searchKey ? this.searchKey.toLowerCase() : '';
        
        this.filteredMeetings = this.groupedMeetings.filter(m =>
            m.summary.toLowerCase().includes(key)
        );

        this.selectAll = this.filteredMeetings.length > 0 && 
                        this.filteredMeetings.every(m => m.selected === true);
    }

    /**
     * Handler for the search input field.
     */
    handleSearch(event) {
        this.searchKey = event.target.value;
        this.applyFilters();
    }

    /**
     * Toggles the selection status of all currently filtered meetings.
     */
    handleSelectAll(event) {
    const checked = event.target.checked;
    this.selectAll = checked;

    this.groupedMeetings = this.groupedMeetings.map(m => {
        if (checked) this.selectedMeetingIds.add(m.id);
        else this.selectedMeetingIds.delete(m.id);

        return { 
            ...m, 
            selected: checked,
            statusLabel: checked ? 'Active' : 'Inactive',
            statusClass: checked ? 'slds-badge slds-theme_success' : 'slds-badge',
            rowClass: checked ? 'meeting-row active-meeting' : 'meeting-row',
            showDateRange: checked && m.isFrequent 
        };
    });
    this.applyFilters();
    }

    /**
     * Handles selection of an individual meeting row.
     */
    handleMeetingSelect(event) {
    const id = event.target.dataset.id;
    const isChecked = event.target.checked;

    this.groupedMeetings = this.groupedMeetings.map(m => {
        if (m.id === id) {
            if (isChecked) this.selectedMeetingIds.add(id);
            else this.selectedMeetingIds.delete(id);

            return { 
                ...m, 
                selected: isChecked,
                statusLabel: isChecked ? 'Active' : 'Inactive',
                statusClass: isChecked ? 'slds-badge slds-theme_success' : 'slds-badge',
                rowClass: isChecked ? 'meeting-row active-meeting' : 'meeting-row',
                showDateRange: isChecked && m.isFrequent 
            };
        }
        return m;
    });
    this.applyFilters();
    }

    /**
     * Toggles the 'Frequent' flag for a meeting to show/hide date range inputs.
     */
    handleFrequencyToggle(event) {
        const id = event.target.dataset.id;
        const isFrequent = event.target.checked;
        
        this.groupedMeetings = this.groupedMeetings.map(m => {
            if (m.id === id) {
                return { ...m, isFrequent: isFrequent, showDateRange: isFrequent };
            }
            return m;
        });
        this.applyFilters();
    }

   /**
     * Updates meeting start or end dates; forces end date to match start for non-frequent meetings.
     */
   handleDateChange(event) {
    const id = event.target.dataset.id;
    const field = event.target.name;
    const value = event.target.value;

    this.groupedMeetings = this.groupedMeetings.map(m => {
        if (m.id === id) {
            let updatedMeeting = { ...m, [field]: value };
            if (!m.isFrequent && field === 'startDate') {
                updatedMeeting.endDate = value;
            }

            return updatedMeeting;
        }
        return m;
    });
    this.applyFilters();
    }

    /**
     * Toggles the visibility of past meetings and reloads from Google.
     */
    handlePastToggle(event) {
        this.showPast = event.target.checked;
        this.showFuture = true
        this.loadMeetings();
    }

    /**
     * Updates the Gemini AI permission checkbox state.
     */
    handleGeminiPermission(event) {
        this.allowGeminiNotes = event.target.checked;
    }

    /**
     * Getter for ISO formatted string of today's date.
     */
    get todayDate() {
        return new Date().toISOString().split('T')[0];
    }

    /**
     * Validates and saves the selected meeting configurations to Salesforce.
     */
    handleSave() {
    const allInputs = [...this.template.querySelectorAll('lightning-input')];
    const allInputsAreValid = allInputs.reduce((validSoFar, inputCmp) => {
        inputCmp.reportValidity();
        return validSoFar && inputCmp.checkValidity();
    }, true);

    let specificErrorMessage = null;
    for (let m of this.groupedMeetings) {
        if (m.selected) {
            const error = this.getMeetingValidationError(m);
            if (error) {
                specificErrorMessage = error;
                break; 
            }
        }
    }

    if (!allInputsAreValid || specificErrorMessage) {
        this.showToast('Validation Error', specificErrorMessage || 'Please fix the errors.', 'error');
        return;
    }

    if (!this.allowGeminiNotes) {
        this.showToast('Permission Required', 'Please enable Gemini AI permissions.', 'warning');
        return;
    }

    const meetingsToSync = this.groupedMeetings
        .filter(m => {
            return m.selected === true || m.isAlreadyInDatabase === true;
        })
        .map(m => {
            return { 
                id: m.id,
                summary: m.summary,
                isRecurring: m.isRecurring,
                isFrequent: m.isFrequent,
                attendeeCount: m.attendeeCount,
                duration: m.duration,
                organizerEmail: m.organizerEmail,
                selected: m.selected,
                startDate: m.startDate,
                endDate: m.endDate,
                attendeeEmails: m.attendeeEmails
            };
        });

    if (meetingsToSync.length === 0) {
        this.showToast('Info', 'No changes to save.', 'info');
        return;
    }

    this.isLoading = true;

    syncMeetingsToDb({ meetingData: meetingsToSync })
        .then(() => {
            this.showToast('Success', 'Configuration updated successfully.', 'success');
            this.isInitialLoad = true;
            return this.loadMeetings(); 
        })
        .catch(error => {
            console.log('error ', error);
            this.showToast('Error', 'An error occurred while saving.', error);
        })
        .finally(() => {
            this.isLoading = false;
        });
}

    isMeetingValid(m) {
        if (!m.startDate || !m.endDate) return false;
        
        const start = new Date(m.startDate);
        const end = new Date(m.endDate);
        const maxDate = new Date(start);
        maxDate.setMonth(maxDate.getMonth() + 3);

        return (end >= start && end <= maxDate);
    }

    /**
     * Validates that end date is after start date and within a 3-month window.
     */
    getMeetingValidationError(m) {
        if (!m.selected) return null;
        if (!m.isFrequent) return null;
        
        if (!m.startDate) {
            return 'Start date is required for recurring meetings.';
        }
        
        const start = new Date(m.startDate);
        const end = new Date(m.endDate);
        
        if (end < start) {
            return `"${m.summary}": End date cannot be earlier than start date.`;
        }
        
        const maxDate = new Date(start);
        maxDate.setMonth(maxDate.getMonth() + 3);
        if (end > maxDate) {
            return `"${m.summary}": Date range cannot exceed 3 months.`;
        }
        
        return null;
    }

    /**
     * Utility to dispatch Toast notifications.
     */
    showToast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}