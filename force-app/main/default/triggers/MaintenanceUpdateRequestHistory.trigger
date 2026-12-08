trigger MaintenanceUpdateRequestHistory on Maintenance_Update_Request__c (after update) { MaintenanceUpdateRequestHistoryHandler.afterUpdate(Trigger.new, Trigger.oldMap); }
