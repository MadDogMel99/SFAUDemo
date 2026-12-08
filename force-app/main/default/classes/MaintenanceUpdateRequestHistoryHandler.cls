public without sharing class MaintenanceUpdateRequestHistoryHandler {
    public static void afterUpdate(List<Maintenance_Update_Request__c> newRows, Map<Id, Maintenance_Update_Request__c> oldRows) {
        Set<Id> assessmentIds = new Set<Id>();
        for (Maintenance_Update_Request__c row : newRows) {
            Maintenance_Update_Request__c oldRow = oldRows.get(row.Id);
            if (row.Audit_Assessment__c != null && row.Decision__c != oldRow.Decision__c && (row.Decision__c == 'Approved' || row.Decision__c == 'Rejected')) assessmentIds.add(row.Audit_Assessment__c);
        }
        if (assessmentIds.isEmpty()) return;
        Map<Id, Maintenance_Audit_Assessment__c> assessments = new Map<Id, Maintenance_Audit_Assessment__c>([SELECT Id, Outcome__c, Finding_Details__c FROM Maintenance_Audit_Assessment__c WHERE Id IN :assessmentIds]);
        List<Audit_Assessment_History__c> entries = new List<Audit_Assessment_History__c>();
        for (Maintenance_Update_Request__c row : newRows) {
            Maintenance_Update_Request__c oldRow = oldRows.get(row.Id);
            if (row.Decision__c == oldRow.Decision__c || (row.Decision__c != 'Approved' && row.Decision__c != 'Rejected')) continue;
            Maintenance_Audit_Assessment__c assessment = assessments.get(row.Audit_Assessment__c);
            if (assessment == null) continue;
            Audit_Assessment_History__c entry = new Audit_Assessment_History__c(Audit_Assessment__c=row.Audit_Assessment__c, Action_Type__c=row.Decision__c == 'Rejected' ? 'Rejected' : 'Field Changed', Actor__c=UserInfo.getUserId(), Event_Timestamp__c=System.now());
            if (row.Decision__c == 'Rejected') { entry.Decision_Reason__c=row.Decision_Reason__c; entry.Field_Name__c='Request ' + row.Name; }
            else if (row.Field_to_Update__c == 'Outcome' && row.Proposed_Outcome__c != assessment.Outcome__c) { entry.Field_Name__c='Outcome'; entry.Previous_Value__c=assessment.Outcome__c; entry.New_Value__c=row.Proposed_Outcome__c; }
            else if (row.Field_to_Update__c == 'Summary / Finding Details' && row.Proposed_Finding_Details__c != assessment.Finding_Details__c) { entry.Field_Name__c='Summary / Finding Details'; entry.Previous_Value__c=assessment.Finding_Details__c; entry.New_Value__c=row.Proposed_Finding_Details__c; }
            else continue;
            entries.add(entry);
        }
        // History is written by automation, not by the reviewing user. System mode retains end-user read-only access.
        if (!entries.isEmpty()) Database.insert(entries, AccessLevel.SYSTEM_MODE);
    }
}
