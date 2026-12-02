/**
 * ――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――
 * Class Name      : MeetingTaskHelper
 * Created Date    : Oct 23, 2026
 * Description     : Helper used by MeetingTaskBatch to pick the assignee of a
 *                   "Suggested next steps" line by matching a user's first name.
 *
 * Change History  :
 *  Date          │   Change
 * ――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――
 *  Oct 23, 2026  │ Initial version
 * ――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――――
 */

public with sharing class MeetingTaskHelper {

    /**
    * getAssigneeIdByNameMatch()
    * Returns the Id of the user a step is meant for, or null if no safe match exists.
    * - Meeting attendees (userEmailMap) are checked first. If several attendees are
    *   named, the one mentioned earliest wins, since Gemini puts the owner first
    *   (e.g. "[Kapil Jangid] Send the proposal").
    * - Otherwise all active users are checked, but only a first name shared by
    *   exactly one user is accepted, so a common name never picks the wrong person.
    * Names are matched as whole words, ignoring case.
    */
    public static Id getAssigneeIdByNameMatch(String step, Map<String, User> userEmailMap, List<User> allActiveUsers){
        if(String.isBlank(step)){
            return null;
        }

        if(userEmailMap != null && !userEmailMap.isEmpty()){
            Id attendeeId = findEarliestMatch(step, userEmailMap.values());
            if(attendeeId != null){
                return attendeeId;
            }
        }

        if(allActiveUsers == null || allActiveUsers.isEmpty()){
            return null;
        }

        Map<String, List<User>> usersByFirstName = new Map<String, List<User>>();
        for(User u : allActiveUsers){
            if(String.isBlank(u.FirstName)){
                continue;
            }
            String key = u.FirstName.trim().toLowerCase();
            if(!usersByFirstName.containsKey(key)){
                usersByFirstName.put(key, new List<User>());
            }
            usersByFirstName.get(key).add(u);
        }

        List<User> uniqueUsers = new List<User>();
        for(List<User> sameName : usersByFirstName.values()){
            if(sameName.size() == 1){
                uniqueUsers.add(sameName[0]);
            }
        }
        return findEarliestMatch(step, uniqueUsers);
    }

    /**
    * findEarliestMatch()
    * Returns the user whose first name appears earliest in the step as a whole word.
    */
    private static Id findEarliestMatch(String step, List<User> users){
        Id bestId;
        Integer bestIndex;

        for(User u : users){
            if(u == null || String.isBlank(u.FirstName)){
                continue;
            }
            Integer index = indexOfWord(step, u.FirstName.trim());
            if(index != -1 && (bestIndex == null || index < bestIndex)){
                bestIndex = index;
                bestId = u.Id;
            }
        }
        return bestId;
    }

    /**
    * indexOfWord()
    * Case-insensitive whole-word search; returns -1 when the word is not found.
    */
    private static Integer indexOfWord(String text, String word){
        Matcher m = Pattern.compile('(?i)(?<![\\p{L}\\p{N}])' + Pattern.quote(word) + '(?![\\p{L}\\p{N}])').matcher(text);
        return m.find() ? m.start() : -1;
    }
}
