@IsTest
private class GoogleCalendarServiceTest {

    private static final String GOOGLE_EMAIL = 'me@example.com';

    private static void connectUser(String accessToken, Datetime expiry){
        update new User(
            Id = UserInfo.getUserId(),
            Google_Access_Token__c  = accessToken,
            Google_Refresh_Token__c = 'stored-refresh',
            Google_Token_Expiry__c  = expiry,
            Google_User_Email__c    = GOOGLE_EMAIL
        );
    }

    private static Map<String, Object> event(String id, String summary, Map<String, Object> organizer,
                                             Map<String, Object> startTime, List<Object> attendees){
        Map<String, Object> e = new Map<String, Object>{
            'id' => id,
            'summary' => summary,
            'organizer' => organizer,
            'start' => startTime,
            'end' => startTime
        };
        if(attendees != null){
            e.put('attendees', attendees);
        }
        return e;
    }

    private static String calendarBody(){
        List<Object> items = new List<Object>{
            event('evt1_20261020T043000Z', 'Weekly Sync',
                  new Map<String, Object>{ 'email' => GOOGLE_EMAIL, 'self' => true },
                  new Map<String, Object>{ 'dateTime' => '2026-10-20T10:00:00+05:30' },
                  new List<Object>{ new Map<String, Object>{ 'email' => 'a@example.com' },
                                    new Map<String, Object>{ 'email' => 'b@example.com' } }),
            // Organizer matched by e-mail (case-insensitive) rather than the "self" flag; all-day event
            event('evt2', 'All-day planning',
                  new Map<String, Object>{ 'email' => 'ME@example.com' },
                  new Map<String, Object>{ 'date' => '2026-10-21' }, null),
            // Someone else's meeting: must be skipped
            event('evt3', 'Not mine',
                  new Map<String, Object>{ 'email' => 'other@example.com' },
                  new Map<String, Object>{ 'dateTime' => '2026-10-22T10:00:00Z' }, null),
            event('evt4', 'Later meeting',
                  new Map<String, Object>{ 'self' => true },
                  new Map<String, Object>{ 'dateTime' => '2026-10-25T09:00:00Z' }, null)
        };
        return JSON.serialize(new Map<String, Object>{ 'items' => items });
    }

    @IsTest
    static void getMyMeetingsReturnsOwnMeetingsNewestFirst(){
        connectUser('valid-access', System.now().addHours(1));
        insert new Meeting_Configuration__c(
            Name = 'Weekly Sync',
            Google_Meeting_Id__c = 'evt1',
            Active__c = true,
            Frequent__c = true,
            Frequent_Start_Date__c = Date.newInstance(2026, 10, 1)
        );
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.CALENDAR_ENDPOINT, 200, calendarBody()));

        Test.startTest();
        List<GoogleCalendarService.CalendarEventWrapper> meetings = GoogleCalendarService.getMyMeetings(true, true);
        Test.stopTest();

        System.assertEquals(3, meetings.size(), 'Meetings organised by others are skipped');
        System.assertEquals('evt4', meetings[0].id);
        System.assertEquals('evt1_20261020T043000Z', meetings[1].id);
        System.assertEquals('evt2', meetings[2].id, 'All-day events have no start time and sort last');

        GoogleCalendarService.CalendarEventWrapper weekly = meetings[1];
        System.assertEquals(true, weekly.isAlreadyInDatabase);
        System.assertEquals(true, weekly.selected);
        System.assertEquals(true, weekly.isFrequent);
        System.assertEquals('2026-10-01', weekly.startDate);
        System.assertEquals(2, weekly.attendeeCount);
        System.assertEquals('a@example.com, b@example.com', weekly.attendeeEmails);
        System.assertEquals(false, meetings[2].isAlreadyInDatabase);
        System.assertEquals(0, meetings[2].attendeeCount);
    }

    @IsTest
    static void getMyMeetingsRefreshesExpiredToken(){
        connectUser('expired-access', System.now().addHours(-1));
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.TOKEN_ENDPOINT, 200, GoogleHttpCalloutMock.tokenBody('fresh-access', null, null))
            .addRoute(GoogleHttpCalloutMock.CALENDAR_ENDPOINT, 200, '{"items":[]}'));

        Test.startTest();
        List<GoogleCalendarService.CalendarEventWrapper> meetings = GoogleCalendarService.getMyMeetings(true, false);
        Test.stopTest();

        System.assertEquals(0, meetings.size());
        User u = [SELECT Google_Access_Token__c FROM User WHERE Id = :UserInfo.getUserId()];
        System.assertEquals('fresh-access', u.Google_Access_Token__c);
    }

    @IsTest
    static void getMyMeetingsHandlesEmptyResponses(){
        connectUser('valid-access', System.now().addHours(1));
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.CALENDAR_ENDPOINT, 200, '{}'));

        Test.startTest();
        System.assertEquals(0, GoogleCalendarService.getMyMeetings(false, true).size());
        System.assertEquals(0, GoogleCalendarService.getMyMeetings(false, false).size());
        Test.stopTest();
    }

    @IsTest
    static void getMyMeetingsThrowsWhenNotConnected(){
        update new User(Id = UserInfo.getUserId(), Google_Access_Token__c = null);

        Boolean thrown = false;
        try {
            GoogleCalendarService.getMyMeetings(true, true);
        } catch (AuraHandledException e) {
            thrown = true;
        }
        System.assert(thrown, 'Disconnected users should get an error');
    }

    @IsTest
    static void getMyMeetingsThrowsOnCalendarError(){
        connectUser('valid-access', System.now().addHours(1));
        Test.setMock(HttpCalloutMock.class, new GoogleHttpCalloutMock()
            .addRoute(GoogleHttpCalloutMock.CALENDAR_ENDPOINT, 500, '{"error":"backendError"}'));

        Boolean thrown = false;
        Test.startTest();
        try {
            GoogleCalendarService.getMyMeetings(true, true);
        } catch (AuraHandledException e) {
            thrown = true;
        }
        Test.stopTest();

        System.assert(thrown, 'Calendar API errors should be surfaced');
    }

    @IsTest
    static void syncMeetingsToDbUpsertsSelectedAndDeselectsExisting(){
        insert new Meeting_Configuration__c(Name = 'Old meeting', Google_Meeting_Id__c = 'evtOld', Active__c = true);

        List<Map<String, Object>> meetingData = new List<Map<String, Object>>{
            new Map<String, Object>{
                'id' => 'evtNew_20261020T043000Z', 'selected' => true, 'summary' => 'New meeting',
                'organizerEmail' => GOOGLE_EMAIL, 'isFrequent' => true, 'attendeeEmails' => 'a@example.com',
                'attendeeCount' => 3, 'startDate' => '2026-10-01', 'endDate' => '2026-12-31'
            },
            new Map<String, Object>{ 'id' => 'evtOld', 'selected' => false, 'summary' => 'Old meeting' },
            new Map<String, Object>{ 'id' => 'evtSkip', 'selected' => false, 'summary' => 'Never selected' }
        };

        Test.startTest();
        GoogleCalendarService.syncMeetingsToDb(meetingData);
        Test.stopTest();

        Map<String, Meeting_Configuration__c> byGoogleId = new Map<String, Meeting_Configuration__c>();
        for(Meeting_Configuration__c c : [SELECT Google_Meeting_Id__c, Name, Active__c, Frequent__c, Attendees__c,
                                          Attendee_Emails__c, Frequent_Start_Date__c, Frequent_End_Date__c
                                          FROM Meeting_Configuration__c]){
            byGoogleId.put(c.Google_Meeting_Id__c, c);
        }

        System.assertEquals(2, byGoogleId.size(), 'Unselected meetings that were never saved are ignored');
        Meeting_Configuration__c created = byGoogleId.get('evtNew');
        System.assertEquals('New meeting', created.Name);
        System.assertEquals(true, created.Active__c);
        System.assertEquals(true, created.Frequent__c);
        System.assertEquals(3, created.Attendees__c);
        System.assertEquals('a@example.com', created.Attendee_Emails__c);
        System.assertEquals(Date.newInstance(2026, 10, 1), created.Frequent_Start_Date__c);
        System.assertEquals(Date.newInstance(2026, 12, 31), created.Frequent_End_Date__c);
        System.assertEquals(false, byGoogleId.get('evtOld').Active__c);
    }
}
