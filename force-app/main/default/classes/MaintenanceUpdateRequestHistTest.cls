@IsTest
private class MaintenanceUpdateRequestHistTest {
    @IsTest
    static void createsFieldChangeAndRejectionHistory() {
        Maintenance_Audit_Assessment__c assessment = new Maintenance_Audit_Assessment__c(
            Name='HN-9 Test Assessment', Status__c='Completed', Outcome__c='Compliant',
            Finding_Details__c='Original finding'
        );
        insert assessment;

        Maintenance_Update_Request__c approved = new Maintenance_Update_Request__c(
            Audit_Assessment__c=assessment.Id, Field_to_Update__c='Outcome',
            Proposed_Outcome__c='Non-Compliant', Decision__c='Pending'
        );
        Maintenance_Update_Request__c rejected = new Maintenance_Update_Request__c(
            Audit_Assessment__c=assessment.Id, Field_to_Update__c='Summary / Finding Details',
            Proposed_Finding_Details__c='Rejected proposal', Decision__c='Pending'
        );
        insert new List<Maintenance_Update_Request__c>{approved, rejected};

        Test.startTest();
        approved.Decision__c='Approved';
        update approved;
        rejected.Decision__c='Rejected';
        rejected.Decision_Reason__c='Insufficient supporting evidence.';
        update rejected;
        Test.stopTest();

        List<Audit_Assessment_History__c> history = [
            SELECT Action_Type__c, Field_Name__c, Previous_Value__c, New_Value__c,
                   Decision_Reason__c, Actor__c, Event_Timestamp__c
            FROM Audit_Assessment_History__c
            WHERE Audit_Assessment__c=:assessment.Id
        ];
        System.assertEquals(2, history.size());
        Map<String, Audit_Assessment_History__c> byAction = new Map<String, Audit_Assessment_History__c>();
        for (Audit_Assessment_History__c entry : history) byAction.put(entry.Action_Type__c, entry);
        System.assertEquals('Outcome', byAction.get('Field Changed').Field_Name__c);
        System.assertEquals('Compliant', byAction.get('Field Changed').Previous_Value__c);
        System.assertEquals('Non-Compliant', byAction.get('Field Changed').New_Value__c);
        System.assertNotEquals(null, byAction.get('Field Changed').Actor__c);
        System.assertEquals('Insufficient supporting evidence.', byAction.get('Rejected').Decision_Reason__c);
        System.assertNotEquals(null, byAction.get('Rejected').Event_Timestamp__c);
    }
}
