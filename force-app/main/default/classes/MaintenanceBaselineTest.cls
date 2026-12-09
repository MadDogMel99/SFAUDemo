@IsTest
private class MaintenanceBaselineTest {
    @TestSetup
    static void users() {
        Profile p = [SELECT Id FROM Profile WHERE Name = 'Minimum Access - Salesforce' LIMIT 1];
        List<User> people = new List<User>();
        for (String role : new List<String>{'auditor','reviewer'}) {
            people.add(new User(LastName='Maintenance '+role, Alias=role.left(8),
                Email='maintenance.'+role+'@example.invalid',
                Username='maintenance.'+role+'.'+UserInfo.getOrganizationId()+'.'+DateTime.now().getTime()+'@example.invalid',
                TimeZoneSidKey='Australia/Sydney', LocaleSidKey='en_AU',
                EmailEncodingKey='UTF-8', LanguageLocaleKey='en_US', ProfileId=p.Id));
        }
        insert people;
        Map<String,Id> sets = new Map<String,Id>();
        for (PermissionSet ps : [SELECT Id,Name FROM PermissionSet WHERE Name IN ('Maintenance_Auditor','Maintenance_Reviewer')]) sets.put(ps.Name,ps.Id);
        insert new List<PermissionSetAssignment>{
            new PermissionSetAssignment(AssigneeId=people[0].Id,PermissionSetId=sets.get('Maintenance_Auditor')),
            new PermissionSetAssignment(AssigneeId=people[1].Id,PermissionSetId=sets.get('Maintenance_Auditor')),
            new PermissionSetAssignment(AssigneeId=people[1].Id,PermissionSetId=sets.get('Maintenance_Reviewer'))};
    }
    static User persona(String role) { return [SELECT Id FROM User WHERE LastName = :('Maintenance '+role) LIMIT 1]; }
    static Maintenance_Audit_Assessment__c assessment() {
        Maintenance_Audit_Assessment__c a = new Maintenance_Audit_Assessment__c(Name='Verification only',Status__c='Completed',Outcome__c='Non-Compliant',Finding_Details__c='Original finding');
        insert a; return a;
    }
    static Maintenance_Update_Request__c request(Id parent,String field) {
        Maintenance_Update_Request__c r = new Maintenance_Update_Request__c(Audit_Assessment__c=parent,Field_to_Update__c=field);
        if(field=='Outcome') r.Proposed_Outcome__c='Compliant'; else r.Proposed_Finding_Details__c='Revised finding';
        insert as system r; return r;
    }
    static void decide(Maintenance_Update_Request__c r,String decision) { r.Decision__c=decision; r.Decision_Reason__c='Reason for '+decision; }

    static Maintenance_Audit_Assessment__c reload(Id id) { return [SELECT Name,Status__c,Outcome__c,Finding_Details__c,Comments__c FROM Maintenance_Audit_Assessment__c WHERE Id=:id]; }
    static void fails(SObject record,String message) {
        Database.SaveResult result=Database.update(record,false,AccessLevel.SYSTEM_MODE);
        Assert.isFalse(result.isSuccess(),message);
    }
    @IsTest static void approveOutcomeOnly() {
        System.runAs(persona('reviewer')) {
            Maintenance_Audit_Assessment__c a=assessment(); Maintenance_Update_Request__c r=request(a.Id,'Outcome');
            decide(r,'Approved'); update as system r;
            a=reload(a.Id); Assert.areEqual('Compliant',a.Outcome__c); Assert.areEqual('Original finding',a.Finding_Details__c);
            decide(r,'Rejected'); fails(r,'A second decision must fail');
        }
    }
    @IsTest static void approveFindingOnly() {
        System.runAs(persona('reviewer')) {
            Maintenance_Audit_Assessment__c a=assessment(); Maintenance_Update_Request__c r=request(a.Id,'Summary / Finding Details');
            decide(r,'Approved'); update as system r;
            a=reload(a.Id); Assert.areEqual('Non-Compliant',a.Outcome__c); Assert.areEqual('Revised finding',a.Finding_Details__c);
        }
    }
    @IsTest static void rejectionPreservesBoth() {
        System.runAs(persona('reviewer')) {
            Maintenance_Audit_Assessment__c a=assessment(); Maintenance_Update_Request__c r=request(a.Id,'Summary / Finding Details');
            decide(r,'Rejected'); update as system r;
            a=reload(a.Id); Assert.areEqual('Non-Compliant',a.Outcome__c); Assert.areEqual('Original finding',a.Finding_Details__c);
        }
    }
    @IsTest static void auditorCannotReview() {
        System.runAs(persona('auditor')) {
            Assert.isFalse(FeatureManagement.checkPermission('Review_Maintenance_Update_Requests'));
            Assert.isFalse(Schema.sObjectType.Maintenance_Update_Request__c.isUpdateable());
            Assert.isFalse(Schema.sObjectType.Maintenance_Update_Request__c.isCreateable());
            Maintenance_Audit_Assessment__c a=assessment(); Maintenance_Update_Request__c r=request(a.Id,'Outcome');
            decide(r,'Rejected'); fails(r,'An auditor cannot review');
            Assert.areEqual('Pending',[SELECT Decision__c FROM Maintenance_Update_Request__c WHERE Id=:r.Id].Decision__c);
        }
    }
    @IsTest static void finalisationAndStaleRequest() {
        System.runAs(persona('reviewer')) {
            Maintenance_Audit_Assessment__c a=assessment(); Maintenance_Update_Request__c r=request(a.Id,'Outcome');
            a.Status__c='Finalised'; update a;
            a.Comments__c='General notes after finalisation'; update a;
            Assert.areEqual('General notes after finalisation',reload(a.Id).Comments__c);
            fails(new Maintenance_Audit_Assessment__c(Id=a.Id,Outcome__c='Compliant'),'Finalised Outcome is locked');
            fails(new Maintenance_Audit_Assessment__c(Id=a.Id,Finding_Details__c='Blocked'),'Finalised finding is locked');
            fails(new Maintenance_Audit_Assessment__c(Id=a.Id,Name='Blocked'),'Finalised name is locked');
            fails(new Maintenance_Audit_Assessment__c(Id=a.Id,Status__c='Completed'),'Finalised assessment cannot reopen');
            decide(r,'Approved'); fails(r,'A request raised before finalisation cannot be approved');
            decide(r,'Rejected'); fails(r,'A request raised before finalisation cannot be rejected');
            Assert.areEqual('Pending',[SELECT Decision__c FROM Maintenance_Update_Request__c WHERE Id=:r.Id].Decision__c);
            Database.SaveResult created=Database.insert(new Maintenance_Update_Request__c(Audit_Assessment__c=a.Id,Field_to_Update__c='Outcome',Proposed_Outcome__c='Compliant'),false,AccessLevel.SYSTEM_MODE);
            Assert.isFalse(created.isSuccess(),'Cannot submit a request after finalisation');
        }
    }
    @IsTest static void directEditsAndUnchangedProposalsFail() {
        System.runAs(persona('auditor')) {
            Maintenance_Audit_Assessment__c a=assessment();
            fails(new Maintenance_Audit_Assessment__c(Id=a.Id,Outcome__c='Compliant'),'Completed outcome requires a request');
            fails(new Maintenance_Audit_Assessment__c(Id=a.Id,Finding_Details__c='Blocked'),'Completed finding requires a request');
            for(String f : new List<String>{'Outcome','Summary / Finding Details'}) {
                Maintenance_Update_Request__c r=new Maintenance_Update_Request__c(Audit_Assessment__c=a.Id,Field_to_Update__c=f);
                if(f=='Outcome') r.Proposed_Outcome__c=a.Outcome__c; else r.Proposed_Finding_Details__c=a.Finding_Details__c;
                Assert.isFalse(Database.insert(r,false,AccessLevel.SYSTEM_MODE).isSuccess(),'Unchanged proposals must fail');
            }
        }
    }
    @IsTest static void draftLifecycle() {
        System.runAs(persona('auditor')) {
            Maintenance_Audit_Assessment__c a=new Maintenance_Audit_Assessment__c(Name='Draft test'); insert a;
            a.Outcome__c='Compliant'; a.Finding_Details__c='Draft edit'; update a;
            a.Status__c='Completed'; update a;
            Assert.areEqual('Completed',reload(a.Id).Status__c);
        }
    }
    @IsTest static void blockedApprovalStaysPending() {
        System.runAs(persona('reviewer')) {
            Maintenance_Audit_Assessment__c a=assessment(); Maintenance_Update_Request__c r=request(a.Id,'Outcome');
            a.Status__c='Finalised'; update a; decide(r,'Approved');
            fails(r,'Failed approval cannot persist Approved');
            Assert.areEqual('Pending',[SELECT Decision__c FROM Maintenance_Update_Request__c WHERE Id=:r.Id].Decision__c);
            Assert.areEqual('Non-Compliant',reload(a.Id).Outcome__c);
        }
    }
}