/**
 * @description Service class to manage Google Calendar integrations.
 * Handles fetching events from the Google Calendar API (via the per-user Google_Calendar
 * Named Credential, which stores and refreshes OAuth tokens) and synchronizing them with
 * Salesforce Meeting Configuration records. Only meetings organized by the running user
 * are returned, and configurations owned by other users are never overwritten.
 * @author Sunny Agarwal
 * @date 2026-11-30
 * @group Google Calendar Integration
 */
public with sharing class GoogleCalendarService {

    /** Read timeout (ms) applied to every Google API callout (platform maximum is 120000). */
    private static final Integer CALLOUT_TIMEOUT_MS = 20000;

    /** Max length of Meeting_Configuration__c.Name, read from schema so it tracks field changes. */
    private static final Integer CONFIG_NAME_MAX_LENGTH = Meeting_Configuration__c.Name.getDescribe().getLength();

    /** Basic email syntax check applied to client-supplied attendee addresses. */
    private static final Pattern EMAIL_PATTERN = Pattern.compile('^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$');

    /** Max length of Meeting_Configuration__c.Attendee_Emails__c, read from schema so it tracks field changes. */
    private static final Integer ATTENDEE_EMAILS_MAX_LENGTH = Meeting_Configuration__c.Attendee_Emails__c.getDescribe().getLength();

    /** Name used when a Google event has no title, so the record never shows its raw Id. */
    private static final String UNTITLED_MEETING_NAME = 'Untitled meeting';

    /** Number of days before/after today included in the meeting window. */
    private static final Integer MEETING_WINDOW_DAYS = 30;

    /** Max events requested from Google in one call; pagination is not used, so later events are not returned. */
    private static final Integer GOOGLE_MAX_RESULTS = 2500;

    /** HTTP status returned by Google on success. */
    private static final Integer HTTP_OK = 200;

    /** HTTP status returned by Google when the OAuth token is invalid or expired. */
    private static final Integer HTTP_UNAUTHORIZED = 401;

    /** Separator Google appends between a recurring event's base id and the occurrence suffix. */
    private static final String OCCURRENCE_SEPARATOR = '_';


    /**
     * @description Data wrapper for Google Calendar events. Used to pass formatted 
     * meeting data to Lightning Web Components.
     */
    public class CalendarEventWrapper {
        /** Google event id, including any recurring-occurrence suffix. */
        @AuraEnabled public String id;
        /** Event title as shown in Google Calendar. */
        @AuraEnabled public String summary;
        /** Organizer email address. */
        @AuraEnabled public String organizer;
        /** Event start as returned by Google (ISO datetime or yyyy-MM-dd for all-day). */
        @AuraEnabled public String startDateTime;
        /** Event end as returned by Google (ISO datetime or yyyy-MM-dd for all-day). */
        @AuraEnabled public String endDateTime;
        /** Number of attendees on the event. */
        @AuraEnabled public Integer attendeeCount;
        /** True when an active configuration exists for this meeting. */
        @AuraEnabled public Boolean selected = false;
        /** True when the saved configuration is marked as frequent. */
        @AuraEnabled public Boolean isFrequent = false;
        /** Saved frequent-meeting start date (yyyy-MM-dd) or empty. */
        @AuraEnabled public String startDate;
        /** Saved frequent-meeting end date (yyyy-MM-dd) or empty. */
        @AuraEnabled public String endDate;
        /** Parsed start used server-side for sorting; not exposed to the LWC. */
        public Datetime startDateTimeValue;
        /** True when a configuration record already exists for this meeting. */
        @AuraEnabled public Boolean isAlreadyInDatabase = false;
        /** Comma-separated attendee email addresses. */
        @AuraEnabled public String attendeeEmails;
    }  


    /**
     * @description Fetches Google Calendar events based on date filters through the
     * per-user Google_Calendar Named Credential (Salesforce injects and refreshes the token).
     * @param includeFuture Boolean flag to include upcoming meetings (next 30 days).
     * @param includePast Boolean flag to include previous meetings (last 30 days).
     * @return List<CalendarEventWrapper> Sorted list of calendar events matched against existing DB records.
     * @throws AuraHandledException If authentication fails or API returns an error.
     */    
    @AuraEnabled(cacheable=true)
    public static List<CalendarEventWrapper> getMyMeetings(Boolean includeFuture, Boolean includePast) {
        List<CalendarEventWrapper> meetings = new List<CalendarEventWrapper>();

        // LWC may pass null for unchecked filters; treat null as false and skip all queries/callouts when nothing is requested
        includeFuture = includeFuture == true;
        includePast = includePast == true;
        if (!includeFuture && !includePast) {
            return meetings;
        }
        try {
            meetings = fetchOwnedEvents(includeFuture, includePast, getCurrentUserGoogleEmail());
            if (meetings.isEmpty()) {
                return meetings;
            }
            Set<String> baseIds = new Set<String>();
            for (CalendarEventWrapper meeting : meetings) {
                baseIds.add(toBaseId(meeting.id));
            }
            Map<String, Meeting_Configuration__c> existingConfigs = loadOwnedConfigs(baseIds);
            for (CalendarEventWrapper meeting : meetings) {
                applySavedConfig(meeting, existingConfigs.get(toBaseId(meeting.id)));
            }
            meetings.sort(new LatestMeetingComparator());
        } catch (AuraHandledException auraException) {
            throw auraException;
        } catch (Exception unexpectedException) {
            // Don't expose raw platform messages (NPE, JSON cast) to the UI
            String msg = 'Unable to load meetings. Please try again or contact your administrator.';
            AuraHandledException safeException = new AuraHandledException(msg);
            safeException.setMessage(msg);
            safeException.initCause(unexpectedException);
            throw safeException;
        }
        return meetings;
    }

    /**
     * @description Returns the running user's Google email in user mode, or null when not set.
     * @return String Google_User_Email__c of the running user.
     * @throws QueryException When the running user cannot read Google_User_Email__c.
     */
    private static String getCurrentUserGoogleEmail() {
        List<User> currentUsers = [SELECT Google_User_Email__c FROM User WHERE Id = :UserInfo.getUserId() WITH USER_MODE LIMIT 1];
        return currentUsers.isEmpty() ? null : currentUsers[0].Google_User_Email__c;
    }

    /**
     * @description Calls Google and keeps only the events organized by the running user (Google order,
     * no saved-configuration data applied).
     * @param includeFuture Include the next MEETING_WINDOW_DAYS days.
     * @param includePast Include the previous MEETING_WINDOW_DAYS days.
     * @param userGoogleEmail Running user's Google email, used when Google does not flag the organizer as self.
     * @return List<CalendarEventWrapper> Events organized by the running user.
     * @throws AuraHandledException When the callout fails or Google returns an error status.
     */
    private static List<CalendarEventWrapper> fetchOwnedEvents(Boolean includeFuture, Boolean includePast, String userGoogleEmail) {
        List<CalendarEventWrapper> ownedEvents = new List<CalendarEventWrapper>();
        for (Object item : fetchGoogleEvents(buildEventsEndpoint(includeFuture, includePast))) {
            CalendarEventWrapper wrap = toWrapper((Map<String, Object>) item, userGoogleEmail);
            if (wrap != null) {
                ownedEvents.add(wrap);
            }
        }
        return ownedEvents;
    }

    /**
     * @description Returns the running user's organized events across the full past + future window,
     * keyed by base id, so syncMeetingsToDb can verify client-supplied ids server-side. Recurring
     * occurrences collapse to the first occurrence returned by Google.
     * @param userGoogleEmail Running user's Google email.
     * @return Map<String, CalendarEventWrapper> Owned events keyed by base Google id.
     * @throws AuraHandledException When the callout fails or Google returns an error status.
     */
    private static Map<String, CalendarEventWrapper> fetchOwnedEventsByBaseId(String userGoogleEmail) {
        Map<String, CalendarEventWrapper> eventsByBaseId = new Map<String, CalendarEventWrapper>();
        for (CalendarEventWrapper wrap : fetchOwnedEvents(true, true, userGoogleEmail)) {
            String baseId = toBaseId(wrap.id);
            if (String.isNotBlank(baseId) && !eventsByBaseId.containsKey(baseId)) {
                eventsByBaseId.put(baseId, wrap);
            }
        }
        return eventsByBaseId;
    }

    /**
     * @description Builds the Google Calendar events endpoint for the requested date window.
     * Pagination is intentionally not used: at most GOOGLE_MAX_RESULTS events are returned per window.
     * @param includeFuture Include the next MEETING_WINDOW_DAYS days.
     * @param includePast Include the previous MEETING_WINDOW_DAYS days.
     * @return String Named Credential endpoint with query parameters.
     */
    private static String buildEventsEndpoint(Boolean includeFuture, Boolean includePast) {
        Datetime startOfToday = Datetime.newInstance(Date.today(), Time.newInstance(0, 0, 0, 0));
        Datetime timeMin = includePast ? startOfToday.addDays(-MEETING_WINDOW_DAYS) : startOfToday;
        Datetime timeMax = includeFuture ? startOfToday.addDays(MEETING_WINDOW_DAYS) : startOfToday;

        String timeMinStr = timeMin.formatGMT('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');
        String timeMaxStr = timeMax.formatGMT('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'');

        return 'callout:Google_Calendar/calendar/v3/calendars/primary/events'
            + '?singleEvents=true&orderBy=startTime'
            + '&timeMin=' + EncodingUtil.urlEncode(timeMinStr, 'UTF-8')
            + '&timeMax=' + EncodingUtil.urlEncode(timeMaxStr, 'UTF-8')
            + '&maxResults=' + GOOGLE_MAX_RESULTS
            // Only request the fields this class reads to keep heap/CPU usage low.
            + '&fields=' + EncodingUtil.urlEncode('items(id,summary,organizer,start,end,attendees/email)', 'UTF-8');
    }

    /**
     * @description Sends the GET callout and returns the raw 'items' list.
     * @param endpoint Endpoint built by buildEventsEndpoint.
     * @return List<Object> Raw Google event maps; empty when Google returns no items.
     * @throws AuraHandledException When the callout fails, the token is invalid or Google returns a non-200 status.
     */
    private static List<Object> fetchGoogleEvents(String endpoint) {
        HttpRequest req = new HttpRequest();
        req.setEndpoint(endpoint);
        req.setMethod('GET');
        req.setTimeout(CALLOUT_TIMEOUT_MS);
        // No Authorization header: the per-user External Credential injects it

        HttpResponse res;
        try {
            res = new Http().send(req);
        } catch (CalloutException calloutException) {
            // Raised e.g. when the user has not authenticated the per-user principal
            String msg = 'Unable to reach Google Calendar. Make sure your Google account is connected under My Personal Information > External Credentials, then try again.';
            AuraHandledException safeException = new AuraHandledException(msg);
            safeException.setMessage(msg);
            safeException.initCause(calloutException);
            throw safeException;
        }

        if (res.getStatusCode() == HTTP_UNAUTHORIZED) {
            throw new AuraHandledException('Your Google session has expired. Please reconnect your Google account.');
        }
        if (res.getStatusCode() != HTTP_OK) {
            throw new AuraHandledException('Google API Error (' + res.getStatusCode() + '): ' + res.getStatus());
        }

        Map<String, Object> response = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
        List<Object> items = (List<Object>) response.get('items');
        return items == null ? new List<Object>() : items;
    }

    /**
     * @description Maps one Google event to a wrapper when the running user is its organizer.
     * @param event Raw Google event map.
     * @param userGoogleEmail Running user's Google email.
     * @return CalendarEventWrapper The wrapper, or null when the event is organized by someone else.
     */
    private static CalendarEventWrapper toWrapper(Map<String, Object> event, String userGoogleEmail) {
        Map<String, Object> organizerMap = (Map<String, Object>) event.get('organizer');
        String organizerEmail = '';
        Boolean isSelf = false;
        if (organizerMap != null) {
            organizerEmail = organizerMap.containsKey('email') ? (String) organizerMap.get('email') : '';
            isSelf = organizerMap.containsKey('self') ? (Boolean) organizerMap.get('self') : false;
        }

        Boolean isMine = isSelf == true || (String.isNotBlank(userGoogleEmail) && userGoogleEmail.equalsIgnoreCase(organizerEmail));
        if (!isMine) {
            return null;
        }

        CalendarEventWrapper wrap = new CalendarEventWrapper();
        wrap.id = (String) event.get('id');
        wrap.summary = (String) event.get('summary');
        wrap.organizer = String.isNotBlank(organizerEmail) ? organizerEmail : userGoogleEmail;
        wrap.startDateTime = getDateTime(event, 'start');
        wrap.endDateTime = getDateTime(event, 'end');

        if (wrap.startDateTime != null) {
            if (wrap.startDateTime.contains('T')) {
                // ISO 8601 with offset, e.g. 2026-11-26T10:00:00+05:30
                wrap.startDateTimeValue = (Datetime) JSON.deserialize('"' + wrap.startDateTime + '"', Datetime.class);
            } else {
                // All-day event (yyyy-MM-dd)
                wrap.startDateTimeValue = Datetime.newInstanceGmt(Date.valueOf(wrap.startDateTime), Time.newInstance(0, 0, 0, 0));
            }
        }

        List<Object> attendees = (List<Object>) event.get('attendees');
        List<String> emailList = new List<String>();
        if (attendees != null) {
            wrap.attendeeCount = attendees.size();
            for (Object attObj : attendees) {
                Map<String, Object> attMap = (Map<String, Object>) attObj;
                String email = (String) attMap.get('email');
                if (String.isNotBlank(email)) {
                    emailList.add(email);
                }
            }
        } else {
            wrap.attendeeCount = 0;
        }
        wrap.attendeeEmails = String.join(emailList, ', ');
        return wrap;
    }

    /**
     * @description Loads the running user's existing configurations for the given base ids (user mode).
     * @param baseIds Base Google event ids.
     * @return Map<String, Meeting_Configuration__c> Configurations keyed by Google_Meeting_Id__c; empty for empty input.
     */
    private static Map<String, Meeting_Configuration__c> loadOwnedConfigs(Set<String> baseIds) {
        Map<String, Meeting_Configuration__c> existingConfigs = new Map<String, Meeting_Configuration__c>();
        if (baseIds == null || baseIds.isEmpty()) {
            return existingConfigs;
        }
        for (Meeting_Configuration__c config : [SELECT Google_Meeting_Id__c, Frequent__c, Active__c,
                                                Frequent_Start_Date__c, Frequent_End_Date__c
                                                FROM Meeting_Configuration__c
                                                WHERE Google_Meeting_Id__c IN :baseIds
                                                AND OwnerId = :UserInfo.getUserId()
                                                WITH USER_MODE]) {
            existingConfigs.put(config.Google_Meeting_Id__c, config);
        }
        return existingConfigs;
    }

    /**
     * @description Copies saved configuration state onto a wrapper so the LWC shows current selections.
     * @param wrap Meeting wrapper to update.
     * @param sfConfig Saved configuration, or null when none exists (wrapper is left unchanged).
     */
    private static void applySavedConfig(CalendarEventWrapper wrap, Meeting_Configuration__c sfConfig) {
        if (sfConfig == null) {
            return;
        }
        wrap.selected = (sfConfig.Active__c == true);
        wrap.isFrequent = (sfConfig.Frequent__c == true);
        wrap.startDate = sfConfig.Frequent_Start_Date__c != null ? String.valueOf(sfConfig.Frequent_Start_Date__c) : '';
        wrap.endDate = sfConfig.Frequent_End_Date__c != null ? String.valueOf(sfConfig.Frequent_End_Date__c) : '';
        wrap.isAlreadyInDatabase = true;
    }

    /**
     * @description Custom comparator to sort meeting wrappers by start date in descending order.
     */
    public class LatestMeetingComparator implements Comparator<CalendarEventWrapper> { 
        /**
         * @description Orders meetings newest first; meetings without a parsed start sort last.
         * @param a First meeting wrapper.
         * @param b Second meeting wrapper.
         * @return Integer Negative when a starts after b, positive when before, 0 when equal.
         */
        public Integer compare(CalendarEventWrapper a, CalendarEventWrapper b) {
            if (a.startDateTimeValue == null && b.startDateTimeValue == null) return 0;
            if (a.startDateTimeValue == null) return 1;
            if (b.startDateTimeValue == null) return -1;
            if (a.startDateTimeValue == b.startDateTimeValue) return 0;
            if (a.startDateTimeValue > b.startDateTimeValue) return -1;
            return 1;           
        }       
    }

    /**
     * @description Safely extracts date/time strings from the Google Event nested maps.
     * @param event The map representing a single Google Calendar event.
     * @param key The key ('start' or 'end') to inspect.
     * @return String The extracted ISO date string.
     */
    private static String getDateTime(Map<String, Object> event, String key) {
        Map<String, Object> dt = (Map<String, Object>) event.get(key);
        if (dt == null) return null;
        if (dt.containsKey('dateTime')) return (String) dt.get('dateTime');
        if (dt.containsKey('date')) return (String) dt.get('date');
        return null;
    }

    /**
     * @description Strips the recurring-occurrence suffix so all instances of a recurring
     * Google event map to one Meeting_Configuration__c record.
     * @param googleEventId Full Google event id (may be null).
     * @return String Base id, or '' when the id is blank.
     */
    private static String toBaseId(String googleEventId) {
        return String.isBlank(googleEventId) ? '' : googleEventId.substringBefore(OCCURRENCE_SEPARATOR);
    }

    /**
     * @description Upserts meeting configuration records from LWC data.
     * Strips occurrence suffixes from Google IDs to ensure correct record mapping.
     * Side effects: one Google Calendar callout (before any DML) to verify that every id is a
     * meeting organized by the running user; Name and attendee data are taken from Google, not
     * the client. Upserts by Google_Meeting_Id__c, sets Active__c = false for existing records the
     * user unselected, and rejects ids owned by other users.
     * @param meetingData List of maps containing selected meeting details from the LWC UI.
     * @throws AuraHandledException When client data is invalid (e.g. end date before start date), a meeting
     * cannot be verified in Google Calendar, is already configured by another user, or the save fails.
     */
    @AuraEnabled
    public static void syncMeetingsToDb(List<Map<String, Object>> meetingData) {
        if (meetingData == null || meetingData.isEmpty()) {
            return;
        }
        List<Meeting_Configuration__c> configsToUpsert = new List<Meeting_Configuration__c>();
        Set<String> incomingIds = new Set<String>();
        // Organizer is resolved server-side once; null when the user has no Google email set
        String currentUserGoogleEmail;
        try {
            currentUserGoogleEmail = getCurrentUserGoogleEmail();
        } catch (QueryException userQueryException) {
            throw new AuraHandledException('You do not have access to your Google account settings. Please contact your administrator.');
        }

        for (Map<String, Object> meetingRow : meetingData) {
            Object rawIncomingId = meetingRow.get('id');
            String incomingGoogleId = rawIncomingId instanceof String ? (String) rawIncomingId : null;
            if (String.isNotBlank(incomingGoogleId)) incomingIds.add(toBaseId(incomingGoogleId));
        }
        if (incomingIds.isEmpty()) {
            return;
        }
        // Re-check client ids against Google: only meetings the running user organizes may be saved.
        // The callout must run before any DML in this transaction.
        Map<String, CalendarEventWrapper> ownedEventsByBaseId;
        try {
            ownedEventsByBaseId = fetchOwnedEventsByBaseId(currentUserGoogleEmail);
        } catch (AuraHandledException auraException) {
            throw auraException;
        } catch (Exception unexpectedException) {
            String msg = 'Unable to verify your meetings in Google Calendar. Please try again or contact your administrator.';
            AuraHandledException safeException = new AuraHandledException(msg);
            safeException.setMessage(msg);
            safeException.initCause(unexpectedException);
            throw safeException;
        }
        if (!ownedEventsByBaseId.keySet().containsAll(incomingIds)) {
            throw new AuraHandledException('One or more selected meetings could not be verified as organized by you in Google Calendar. Please refresh the list and try again.');
        }
        Set<String> existingIds = new Set<String>();
        // Ids already used by records owned by other users; never overwrite those
        Set<String> foreignIds = new Set<String>();
        // Ownership guard runs without sharing so it also sees records the user cannot access (see OwnershipGuardSelector)
        Map<String, Id> ownerByGoogleId = new OwnershipGuardSelector().ownerByGoogleId(incomingIds);
        for (String existingGoogleId : ownerByGoogleId.keySet()) {
            if (ownerByGoogleId.get(existingGoogleId) == UserInfo.getUserId()) {
                existingIds.add(existingGoogleId);
            } else {
                foreignIds.add(existingGoogleId);
            }
        }
       
        for (Map<String, Object> meetingRow : meetingData) {
            Object rawId = meetingRow.get('id');
            String fullId = rawId instanceof String ? (String) rawId : null;
            if (String.isBlank(fullId)) continue;
            String googleId = toBaseId(fullId);
            // Ids that failed validation in the first pass were never added to incomingIds
            if (!incomingIds.contains(googleId)) continue;
            // Never overwrite a configuration owned by another user; tell the user instead of silently dropping it
            if (foreignIds.contains(googleId)) {
                throw new AuraHandledException('One or more selected meetings are already configured by another user and cannot be saved. Please contact your administrator.');
            }
            // Normalize so a missing or non-boolean flag is treated as false
            Boolean selected = meetingRow.get('selected') == true;

            if (selected || existingIds.contains(googleId)) {
                Meeting_Configuration__c config = new Meeting_Configuration__c();
                config.Google_Meeting_Id__c = googleId;
                // Name and attendee data come from the verified Google event, never from the client payload
                CalendarEventWrapper googleEvent = ownedEventsByBaseId.get(googleId);
                // Long Google titles would throw STRING_TOO_LONG and fail the entire upsert
                config.Name = String.isNotBlank(googleEvent.summary)
                    ? googleEvent.summary.abbreviate(CONFIG_NAME_MAX_LENGTH)
                    : UNTITLED_MEETING_NAME;
                config.Active__c = selected;
                // Never trust a client-supplied organizer: use the server-verified Google organizer
                // (toWrapper already falls back to the user's configured Google email)
                config.Organizer__c = googleEvent.organizer;
                config.Frequent__c = meetingRow.get('isFrequent') == true;
                config.Attendee_Emails__c = sanitizeAttendeeEmails(googleEvent.attendeeEmails);
                config.Attendees__c = googleEvent.attendeeCount;

                Date frequentStartDate = parseClientDate(meetingRow.get('startDate'), 'start');
                Date frequentEndDate = parseClientDate(meetingRow.get('endDate'), 'end');
                if (frequentStartDate != null && frequentEndDate != null && frequentEndDate < frequentStartDate) {
                    throw new AuraHandledException('The frequent-meeting end date cannot be before its start date.');
                }
                // Assign even when null so clearing a date in the UI clears it on the saved record
                config.Frequent_Start_Date__c = frequentStartDate;
                config.Frequent_End_Date__c = frequentEndDate;
                
                configsToUpsert.add(config);
            }
        }
        
        if (!configsToUpsert.isEmpty()) {
            // Recurring instances share the same base id - keep one record per external id
            Map<String, Meeting_Configuration__c> uniqueConfigs = new Map<String, Meeting_Configuration__c>();
            for (Meeting_Configuration__c candidateConfig : configsToUpsert) {
                if (!uniqueConfigs.containsKey(candidateConfig.Google_Meeting_Id__c) || candidateConfig.Active__c == true) {
                    uniqueConfigs.put(candidateConfig.Google_Meeting_Id__c, candidateConfig);
                }
            }
            try {
                upsert as user uniqueConfigs.values() Google_Meeting_Id__c;
            } catch (DmlException dmlException) {
                throw new AuraHandledException('Unable to save meeting settings: ' + dmlException.getDmlMessage(0));
            } catch (SecurityException securityException) {
                throw new AuraHandledException('You do not have permission to save meeting settings. Please contact your administrator.');
            }
        }
    }

    /**
     * @description Normalizes the attendee list taken from the verified Google event: keeps only
     * syntactically valid addresses and truncates to the field length so the upsert cannot fail
     * with STRING_TOO_LONG.
     * @param rawValue Comma-separated attendee emails built by toWrapper from the Google response.
     * @return String Cleaned comma-separated email list, or null when nothing valid was supplied.
     */
    private static String sanitizeAttendeeEmails(String rawValue) {
        if (String.isBlank(rawValue)) {
            return null;
        }
        List<String> validEmails = new List<String>();
        for (String candidate : rawValue.split(',')) {
            String trimmedEmail = candidate.trim();
            if (EMAIL_PATTERN.matcher(trimmedEmail).matches()) {
                validEmails.add(trimmedEmail);
            }
        }
        if (validEmails.isEmpty()) {
            return null;
        }
        String joinedEmails = String.join(validEmails, ', ');
        if (joinedEmails.length() <= ATTENDEE_EMAILS_MAX_LENGTH) {
            return joinedEmails;
        }
        // Cut at the last separator that fits instead of abbreviate(), which appends '...' and corrupts the last email
        Integer lastSeparatorIndex = joinedEmails.left(ATTENDEE_EMAILS_MAX_LENGTH + 1).lastIndexOf(',');
        return lastSeparatorIndex > 0 ? joinedEmails.left(lastSeparatorIndex) : null;
    }


    /**
     * @description Parses a client-supplied yyyy-MM-dd date used for frequent-meeting ranges.
     * @param rawValue Value received from the LWC.
     * @param label 'start' or 'end', used to build a meaningful error message.
     * @return Date The parsed date, or null when blank.
     * @throws AuraHandledException When the value is not a valid yyyy-MM-dd date.
     */
    private static Date parseClientDate(Object rawValue, String label) {
        if (rawValue == null) {
            return null;
        }
        if (!(rawValue instanceof String)) {
            throw new AuraHandledException('The frequent-meeting ' + label + ' date is invalid.');
        }
        String dateValue = ((String) rawValue).trim();
        if (String.isBlank(dateValue)) {
            return null;
        }
        try {
            return Date.valueOf(dateValue);
        } catch (TypeException invalidDateException) {
            throw new AuraHandledException('The frequent-meeting ' + label + ' date must use the yyyy-MM-dd format.');
        }
    }

    /**
     * @description Ownership guard only. Declared without sharing because it must see
     * Meeting_Configuration__c records the running user cannot access; otherwise the upsert in
     * syncMeetingsToDb would collide with another user's configuration. Reads only
     * Google_Meeting_Id__c and OwnerId and never returns record data to the client.
     */
    private without sharing class OwnershipGuardSelector {
        /**
         * @description Returns the owner of each existing configuration for the given Google ids.
         * @param googleIds Base Google event ids to check.
         * @return Map<String, Id> OwnerId keyed by Google_Meeting_Id__c; empty for null or empty input.
         */
        public Map<String, Id> ownerByGoogleId(Set<String> googleIds) {
            Map<String, Id> result = new Map<String, Id>();
            if (googleIds == null || googleIds.isEmpty()) {
                return result;
            }
            for (Meeting_Configuration__c existingConfig : [SELECT Google_Meeting_Id__c, OwnerId
                                                            FROM Meeting_Configuration__c
                                                            WHERE Google_Meeting_Id__c IN :googleIds
                                                            WITH SYSTEM_MODE]) {
                result.put(existingConfig.Google_Meeting_Id__c, existingConfig.OwnerId);
            }
            return result;
        }
    }
}