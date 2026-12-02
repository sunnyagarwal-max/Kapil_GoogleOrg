@IsTest
private class MeetingTaskHelperTest {

    private static User fakeUser(String idSuffix, String firstName, String email){
        return new User(Id = '005000000000' + idSuffix, FirstName = firstName, Email = email);
    }

    @IsTest
    static void prefersEarliestNamedAttendee(){
        User kapil = fakeUser('001', 'Kapil', 'kapil@example.com');
        User sunny = fakeUser('002', 'Sunny', 'sunny@example.com');
        Map<String, User> attendees = new Map<String, User>{ kapil.Email => kapil, sunny.Email => sunny };

        Id result = MeetingTaskHelper.getAssigneeIdByNameMatch('[Sunny Agarwal] Share the deck with Kapil', attendees, new List<User>());

        System.assertEquals(sunny.Id, result);
    }

    @IsTest
    static void fallsBackToUniqueActiveUser(){
        User priya = fakeUser('003', 'Priya', 'priya@example.com');

        Id result = MeetingTaskHelper.getAssigneeIdByNameMatch('priya will send the invoice', new Map<String, User>(), new List<User>{ priya });

        System.assertEquals(priya.Id, result);
    }

    @IsTest
    static void ignoresAmbiguousAndPartialNames(){
        List<User> active = new List<User>{
            fakeUser('004', 'Amit', 'amit1@example.com'),
            fakeUser('005', 'Amit', 'amit2@example.com'),
            fakeUser('006', 'Ann', 'ann@example.com')
        };

        System.assertEquals(null, MeetingTaskHelper.getAssigneeIdByNameMatch('Amit to follow up', null, active));
        System.assertEquals(null, MeetingTaskHelper.getAssigneeIdByNameMatch('Annual review next week', null, active));
        System.assertEquals(null, MeetingTaskHelper.getAssigneeIdByNameMatch('', null, active));
    }
}
