@IsTest
private class MaintenanceHistoryTest {
    @TestSetup
    static void users() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce' LIMIT 1];
        List<User> people = new List<User>();
        for (String role : new List<String>{'auditor','reviewer','viewer','none'}) {
            people.add(new User(LastName='History '+role, Alias=role.left(8),
                Email='history.'+role+'@example.invalid',
                Username='history.'+role+'.'+UserInfo.getOrganizationId()+'.'+DateTime.now().getTime()+'@example.invalid',
                TimeZoneSidKey='Australia/Sydney', LocaleSidKey='en_AU',
                EmailEncodingKey='UTF-8', LanguageLocaleKey='en_US', ProfileId=p.Id));
        }
        insert people;
        Map<String,Id> sets = new Map<String,Id>();
        for (PermissionSet ps : [SELECT Id,Name FROM PermissionSet WHERE Name IN ('Maintenance_Auditor','Maintenance_Reviewer','Maintenance_History_Viewer')]) sets.put(ps.Name,ps.Id);
        insert new List<PermissionSetAssignment>{
            new PermissionSetAssignment(AssigneeId=people[0].Id,PermissionSetId=sets.get('Maintenance_Auditor')),
            new PermissionSetAssignment(AssigneeId=people[1].Id,PermissionSetId=sets.get('Maintenance_Auditor')),
            new PermissionSetAssignment(AssigneeId=people[1].Id,PermissionSetId=sets.get('Maintenance_Reviewer')),
            new PermissionSetAssignment(AssigneeId=people[1].Id,PermissionSetId=sets.get('Maintenance_History_Viewer')),
            new PermissionSetAssignment(AssigneeId=people[2].Id,PermissionSetId=sets.get('Maintenance_History_Viewer'))};
    }
    static User persona(String role) { return [SELECT Id FROM User WHERE LastName = :('History '+role) LIMIT 1]; }
    static List<Maintenance_Audit_Assessment__c> assessments(Integer count) {
        List<Maintenance_Audit_Assessment__c> rows = new List<Maintenance_Audit_Assessment__c>();
        for (Integer i = 0; i < count; i++) {
            rows.add(new Maintenance_Audit_Assessment__c(Name='History test '+i,Status__c='Completed',Outcome__c='Non-Compliant',Finding_Details__c='Original finding'));
        }
        insert rows;
        return rows;
    }
    static List<Maintenance_Update_Request__c> requests(List<Maintenance_Audit_Assessment__c> parents,String field) {
        List<Maintenance_Update_Request__c> rows = new List<Maintenance_Update_Request__c>();
        for (Maintenance_Audit_Assessment__c a : parents) {
            Maintenance_Update_Request__c r = new Maintenance_Update_Request__c(Audit_Assessment__c=a.Id,Field_to_Update__c=field);
            if (field == 'Outcome') { r.Proposed_Outcome__c = 'Compliant'; } else { r.Proposed_Finding_Details__c = 'Revised finding'; }
            rows.add(r);
        }
        insert as system rows;
        return rows;
    }
    static void decide(List<Maintenance_Update_Request__c> rows,String decision,String reason) {
        for (Maintenance_Update_Request__c r : rows) { r.Decision__c = decision; r.Decision_Reason__c = reason; }
    }
    static Database.SaveResult decideOne(Maintenance_Update_Request__c r,String decision,String reason) {
        r.Decision__c = decision; r.Decision_Reason__c = reason;
        return Database.update(r,false,AccessLevel.SYSTEM_MODE);
    }

    @IsTest static void shouldRejectDecision_WhenReasonBlank() {
        System.runAs(persona('reviewer')) {
            Maintenance_Update_Request__c r = requests(assessments(1),'Outcome')[0];
            Test.startTest();
            Database.SaveResult blank = decideOne(r,'Approved',null);
            Database.SaveResult spaces = decideOne(r,'Rejected','   ');
            Test.stopTest();
            Assert.isFalse(blank.isSuccess(),'A blank reason must be refused');
            Assert.isFalse(spaces.isSuccess(),'A whitespace-only reason must be refused');
            Assert.areEqual('Enter a reason for your decision.',spaces.getErrors()[0].getMessage(),'Validation message');
            Assert.areEqual('Pending',[SELECT Decision__c FROM Maintenance_Update_Request__c WHERE Id=:r.Id].Decision__c,'Decision stays Pending');
        }
    }
    @IsTest static void shouldStoreReason_WhenApprovedAndRejected() {
        System.runAs(persona('reviewer')) {
            List<Maintenance_Update_Request__c> approved = requests(assessments(1),'Outcome');
            List<Maintenance_Update_Request__c> rejected = requests(assessments(1),'Summary / Finding Details');
            decide(approved,'Approved','Evidence supports the change');
            decide(rejected,'Rejected','Insufficient evidence');
            Test.startTest();
            update as system approved;
            update as system rejected;
            Test.stopTest();
            Assert.areEqual('Evidence supports the change',[SELECT Decision_Reason__c FROM Maintenance_Update_Request__c WHERE Id=:approved[0].Id].Decision_Reason__c,'Approval reason stored');
            Assert.areEqual('Insufficient evidence',[SELECT Decision_Reason__c FROM Maintenance_Update_Request__c WHERE Id=:rejected[0].Id].Decision_Reason__c,'Rejection reason stored');
        }
    }
    @IsTest static void shouldBlockReasonEdit_WhenDecisionMade() {
        System.runAs(persona('reviewer')) {
            Maintenance_Update_Request__c r = requests(assessments(1),'Outcome')[0];
            decide(new List<Maintenance_Update_Request__c>{r},'Rejected','Original reason');
            update as system r;
            r.Decision_Reason__c = 'Edited reason';
            Database.SaveResult result = Database.update(r,false,AccessLevel.SYSTEM_MODE);
            Assert.isFalse(result.isSuccess(),'The reason is fixed once the decision is made');
            Assert.areEqual('Original reason',[SELECT Decision_Reason__c FROM Maintenance_Update_Request__c WHERE Id=:r.Id].Decision_Reason__c,'Reason unchanged');
        }
    }
    @IsTest static void shouldLogRejection_WhenRejected() {
        System.runAs(persona('reviewer')) {
            List<Maintenance_Audit_Assessment__c> parents = assessments(1);
            List<Maintenance_Update_Request__c> rows = requests(parents,'Summary / Finding Details');
            decide(rows,'Rejected','Not supported');
            Test.startTest();
            update as system rows;
            Test.stopTest();
            List<Maintenance_Assessment_History__c> history = [SELECT Action_Type__c,Field_Name__c,Reason__c,Action_By__c,Action_Date_Time__c,Previous_Value__c,New_Value__c,Update_Request__c FROM Maintenance_Assessment_History__c WHERE Audit_Assessment__c=:parents[0].Id];
            Assert.areEqual(1,history.size(),'One history entry per rejection');
            Assert.areEqual('Rejected',history[0].Action_Type__c,'Action type');
            Assert.areEqual('Summary / Finding Details',history[0].Field_Name__c,'Field name');
            Assert.areEqual('Not supported',history[0].Reason__c,'Reason');
            Assert.areEqual(UserInfo.getUserId(),history[0].Action_By__c,'Acting user');
            Assert.isNotNull(history[0].Action_Date_Time__c,'Date and time recorded');
            Assert.isNull(history[0].New_Value__c,'No value change on rejection');
            Assert.areEqual(rows[0].Id,history[0].Update_Request__c,'Linked request');
        }
    }
    @IsTest static void shouldLogOutcomeChange_WhenApproved() {
        System.runAs(persona('reviewer')) {
            List<Maintenance_Audit_Assessment__c> parents = assessments(1);
            List<Maintenance_Update_Request__c> rows = requests(parents,'Outcome');
            decide(rows,'Approved','Corrected after review');
            Test.startTest();
            update as system rows;
            Test.stopTest();
            List<Maintenance_Assessment_History__c> history = [SELECT Action_Type__c,Field_Name__c,Previous_Value__c,New_Value__c,Reason__c,Action_By__c,Action_Date_Time__c FROM Maintenance_Assessment_History__c WHERE Audit_Assessment__c=:parents[0].Id];
            Assert.areEqual(1,history.size(),'One entry for the one changed field');
            Assert.areEqual('Approved',history[0].Action_Type__c,'Action type');
            Assert.areEqual('Outcome',history[0].Field_Name__c,'Field name');
            Assert.areEqual('Non-Compliant',history[0].Previous_Value__c,'Previous value');
            Assert.areEqual('Compliant',history[0].New_Value__c,'New value');
            Assert.areEqual('Corrected after review',history[0].Reason__c,'Reason');
            Assert.areEqual(UserInfo.getUserId(),history[0].Action_By__c,'Approver');
            Assert.areEqual('Compliant',[SELECT Outcome__c FROM Maintenance_Audit_Assessment__c WHERE Id=:parents[0].Id].Outcome__c,'Change applied');
        }
    }
    @IsTest static void shouldStoreFullLongText_WhenFindingApproved() {
        System.runAs(persona('reviewer')) {
            List<Maintenance_Audit_Assessment__c> parents = assessments(1);
            String longText = 'x'.repeat(20000);
            Maintenance_Update_Request__c r = new Maintenance_Update_Request__c(Audit_Assessment__c=parents[0].Id,Field_to_Update__c='Summary / Finding Details',Proposed_Finding_Details__c=longText);
            insert as system r;
            Test.startTest();
            decideOne(r,'Approved','Long finding');
            Test.stopTest();
            Maintenance_Assessment_History__c entry = [SELECT Previous_Value__c,New_Value__c,Previous_Value_Preview__c,New_Value_Preview__c FROM Maintenance_Assessment_History__c WHERE Audit_Assessment__c=:parents[0].Id];
            Assert.areEqual('Original finding',entry.Previous_Value__c,'Previous finding stored');
            Assert.areEqual(20000,entry.New_Value__c.length(),'Full new value stored');
            Assert.areEqual(255,entry.New_Value_Preview__c.length(),'Preview is truncated for list display');
        }
    }
    @IsTest static void shouldCreateEntryPerRequest_WhenBulkDecided() {
        System.runAs(persona('reviewer')) {
            List<Maintenance_Update_Request__c> approvals = requests(assessments(100),'Outcome');
            List<Maintenance_Update_Request__c> rejections = requests(assessments(100),'Summary / Finding Details');
            decide(approvals,'Approved','Bulk approval');
            decide(rejections,'Rejected','Bulk rejection');
            Test.startTest();
            update as system approvals;
            update as system rejections;
            Test.stopTest();
            Assert.areEqual(100,[SELECT COUNT() FROM Maintenance_Assessment_History__c WHERE Action_Type__c='Approved'],'One approved entry per approval');
            Assert.areEqual(100,[SELECT COUNT() FROM Maintenance_Assessment_History__c WHERE Action_Type__c='Rejected'],'One rejected entry per rejection');
        }
    }
    @IsTest static void shouldBlockEditAndDelete_WhenHistoryExists() {
        System.runAs(persona('reviewer')) {
            List<Maintenance_Audit_Assessment__c> parents = assessments(1);
            List<Maintenance_Update_Request__c> rows = requests(parents,'Outcome');
            decide(rows,'Rejected','Reason');
            update as system rows;
            Maintenance_Assessment_History__c entry = [SELECT Id,Reason__c FROM Maintenance_Assessment_History__c WHERE Audit_Assessment__c=:parents[0].Id];
            entry.Reason__c = 'Tampered';
            Assert.isFalse(Database.update(entry,false,AccessLevel.SYSTEM_MODE).isSuccess(),'History cannot be edited');
            Assert.isFalse(Database.delete(entry,false,AccessLevel.SYSTEM_MODE).isSuccess(),'History cannot be deleted');
            Assert.isFalse(Database.delete(parents[0],false,AccessLevel.SYSTEM_MODE).isSuccess(),'An assessment with history cannot be deleted');
            Assert.areEqual('Reason',[SELECT Reason__c FROM Maintenance_Assessment_History__c WHERE Id=:entry.Id].Reason__c,'History unchanged');
        }
    }
    @IsTest static void shouldGrantReadOnlyAccess_WhenHistoryViewer() {
        System.runAs(persona('viewer')) {
            Assert.isTrue(FeatureManagement.checkPermission('View_Assessment_History'),'Viewer sees History Tracking');
            Assert.isTrue(Schema.sObjectType.Maintenance_Assessment_History__c.isAccessible(),'Viewer can read history');
            Assert.isFalse(Schema.sObjectType.Maintenance_Assessment_History__c.isCreateable(),'No create');
            Assert.isFalse(Schema.sObjectType.Maintenance_Assessment_History__c.isUpdateable(),'No edit');
            Assert.isFalse(Schema.sObjectType.Maintenance_Assessment_History__c.isDeletable(),'No delete');
        }
    }
    @IsTest static void shouldShowHistory_WhenAuditor() {
        System.runAs(persona('auditor')) {
            Assert.isTrue(FeatureManagement.checkPermission('View_Assessment_History'),'Auditor sees History Tracking');
            Assert.isTrue(Schema.sObjectType.Maintenance_Assessment_History__c.isAccessible(),'Auditor can read history');
            Assert.isFalse(Schema.sObjectType.Maintenance_Assessment_History__c.isUpdateable(),'Auditor cannot edit history');
        }
    }
    @IsTest static void shouldShowHistory_WhenReviewer() {
        System.runAs(persona('reviewer')) {
            Assert.isTrue(FeatureManagement.checkPermission('View_Assessment_History'),'Reviewer sees History Tracking');
            Assert.isTrue(Schema.sObjectType.Maintenance_Assessment_History__c.isAccessible(),'Reviewer can read history');
            Assert.isFalse(Schema.sObjectType.Maintenance_Assessment_History__c.isDeletable(),'Reviewer cannot delete history');
        }
    }
    @IsTest static void shouldHideHistory_WhenNoPermissionSet() {
        System.runAs(persona('none')) {
            Assert.isFalse(FeatureManagement.checkPermission('View_Assessment_History'),'No permission set means no History Tracking');
            Assert.isFalse(Schema.sObjectType.Maintenance_Assessment_History__c.isAccessible(),'No object access');
        }
    }
}
