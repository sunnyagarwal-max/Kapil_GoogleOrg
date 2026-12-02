/**
 * @description Service class to handle operations related to Meeting Notes and Tasks.
 * This class provides methods to fetch pending tasks, update task details from LWC, 
 * and search for active users.
 */
public with sharing class GoogleGeminiService {
    
    public class UserFilterWrapper {
        @AuraEnabled public List<User> users;
        @AuraEnabled public Boolean canViewAll;
    }
    
    /**
     * @description Retrieves Meeting Notes along with their child 'Not Reviewed' Meeting Tasks.
     * Filters for Meeting Notes where the parent configuration is active and tasks are pending.
     * @return List<Meeting_Note__c> List of Meeting Notes with related tasks.
     */
    @AuraEnabled
    public static List<Meeting_Note__c> getMeetingNotesTask() {
        Id currentUserId = UserInfo.getUserId();
        
        // Check if the user has the 'Meeting_Admin' Custom Permission
        Boolean isMeetingAdmin = FeatureManagement.checkPermission('Meeting_Admin');
        
        // Base query
        String query = 'SELECT Id, Name, Meeting_Configuration__c, ' +
                       ' Meeting_Configuration__r.Name, Meeting_Configuration__r.OwnerId, ' + 
                       ' (SELECT Id, Task_Description__c, Name, Meeting_Note_s_Date__c, ' +
                       ' Assigned_To__c, Assigned_To__r.Name ' +
                       '  FROM MeetingTask__r ' +
                       '  WHERE Status__c = \'Pending Reviewed\' OR Status__c = \'\' ' +
                       '  ORDER BY Meeting_Note_s_Date__c DESC) ' +
                       'FROM Meeting_Note__c ' +
                       'WHERE Meeting_Configuration__c != null AND ' +
                       'Id IN (SELECT Meeting_Note__c FROM Meeting_Task__c WHERE ' +
                       'Status__c = \'Pending Reviewed\' OR Status__c = \'\') ';
    
        // Apply the filter ONLY if the user is NOT a Meeting Admin
        if (!isMeetingAdmin) {
            query += 'AND Meeting_Configuration__r.OwnerId = :currentUserId ';
        }
    
        query += ' ORDER BY Note_Modified_Date__c DESC';
    
        return Database.query(query);
    }
    
    /**
     * @description Updates a list of Meeting Tasks with assignment, status, and Task_Description__c data.
     * Designed to be called from a Lightning Web Component with a list of maps.
     * @param taskDataList List of maps containing 'Id', 'AssignedTo', 'Status', and 'Task_Description__c'.
     * @throws AuraHandledException if any error occurs during DML.
     */
    @AuraEnabled
    public static void updateMeetingTasks(List<Map<String, Object>> taskDataList) {
        try {
            List<Meeting_Task__c> tasksToUpdate = new List<Meeting_Task__c>();
            
            for (Map<String, Object> data : taskDataList) {
                tasksToUpdate.add(new Meeting_Task__c(
                    Id = (Id)data.get('Id'),
                    Assigned_To__c = (Id)data.get('AssignedTo'),
                    Status__c = (String)data.get('Status'),
                    Task_Description__c = (String)data.get('Task_Description')
                ));
            }
            
            if (!tasksToUpdate.isEmpty()) {
                update tasksToUpdate;
            }
        } catch (Exception e) {
            throw new AuraHandledException('Error updating tasks: ' + e.getMessage());
        }
    }
    
    /**
     * @description Fetches active users whose names match the search key.
     * @param searchKey The string to search against user names.
     * @return List<User> List of matching active users.
     */
    @AuraEnabled
    public static List<User> getActiveUsers(String searchKey) {
        String query = '%' + searchKey + '%';
        return [SELECT Id, Name FROM User WHERE IsActive = true AND Name LIKE :query];
    }
    
    /**
     * @description Returns a set of User IDs who have a non-blank Google Access Token.
     * Since Long Text Areas can't be filtered in SOQL, we filter in memory.
     */
    @AuraEnabled
    public static UserFilterWrapper getActiveUsersWithTokens() {
        UserFilterWrapper wrapper = new UserFilterWrapper();
        
        // 1. Check if user is System Admin OR has the Meeting_Admin custom permission
        Id profileId = UserInfo.getProfileId();
        String profileName = [SELECT Name FROM Profile WHERE Id = :profileId LIMIT 1].Name;
        
        Boolean hasMeetingAdminPermission = FeatureManagement.checkPermission('Meeting_Admin');
        
        wrapper.canViewAll = (profileName == 'System Administrator' || hasMeetingAdminPermission);
        
        // 2. Fetch the active users with tokens
        List<User> activeUsers = new List<User>();
        for (User u : [SELECT Id, Name, Google_Access_Token__c FROM User WHERE IsActive = true ORDER BY Name ASC]) {
            if (String.isNotBlank(u.Google_Access_Token__c)) {
                activeUsers.add(u);
            }
        }
        wrapper.users = activeUsers;
        return wrapper;
    }
}