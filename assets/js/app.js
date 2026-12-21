
const STORAGE_KEY = "customer_management_v1_customers";
const FOLLOWUPS_STORAGE_KEY = "customer_management_v1_followups";
const QUOTATIONS_STORAGE_KEY = "customer_management_v1_quotations";

let interestRecords = [];
let reasonRecords = [];
let representativeRecords = [];

let interests = [];
let noSaleReasons = [];
let representatives = [];

let referenceDataLoaded = false;
let referenceDataLoading = false;
let referenceDataLoadPromise = null;
let referenceDataLoadedAt = 0;
const REFERENCE_DATA_TTL_MS = 5 * 60 * 1000;
let editingRepresentativeId = null;
let editingReferenceItemId = null;
let referenceCustomersPage = 1;
let customerImportPreview = null;
let customerImportFile = null;
let customerImportFailedRows = [];
let customerImportOverrideAuditId = null;
let representativeImportPreview = null;
let representativeImportFailedRows = [];
const REFERENCE_CUSTOMERS_PAGE_SIZE = 10;

const seedCustomers = [
  { id: "C000001", customerNumber: "CUST-001", name: "عميل تجريبي", address: "جدة", phone: "0500000000" }
];


const seedFollowups = [
  {
    id: "F000001",
    customerId: "C000001",
    contactDate: "2026-07-10",
    method: "اتصال",
    representative: "أحمد محمد",
    result: "تفاوض",
    quotationNumber: "Q-2026-001",
    noSaleReason: "القرار مؤجل",
    nextFollowupDate: "2026-07-15",
    completed: false,
    notes: "العميل طلب مراجعة التفاصيل الفنية."
  },
  {
    id: "F000002",
    customerId: "C000002",
    contactDate: "2026-07-09",
    method: "واتساب",
    representative: "محمد علي",
    result: "تم إرسال عقد",
    quotationNumber: "Q-2026-002",
    noSaleReason: "السعر مرتفع",
    nextFollowupDate: "2026-07-12",
    completed: false,
    notes: "تم إرسال العرض وينتظر الرد."
  }
];


const seedQuotations = [
  {
    id: "QID000001",
    code: "Q-2026-001",
    customerId: "C000001",
    representative: "أحمد محمد",
    quotationDate: "2026-07-10",
    amount: 18500,
    status: "تحت المراجعة",
    expiryDate: "2026-07-25",
    rejectionReason: "",
    description: "عرض توريد وتركيب نظام تكييف.",
    notes: "بانتظار موافقة الإدارة."
  },
  {
    id: "QID000002",
    code: "Q-2026-002",
    customerId: "C000002",
    representative: "محمد علي",
    quotationDate: "2026-07-09",
    amount: 32000,
    status: "مرفوض",
    expiryDate: "2026-07-20",
    rejectionReason: "السعر مرتفع",
    description: "ثلاجة لحوم تجارية.",
    notes: "طلب العميل مراجعة السعر."
  }
];

let customers = [];
let customersLoaded = false;
let customersLoading = false;
let customersPage = 1;
const CUSTOMERS_PAGE_SIZE = 10;
let followups = [];
let followupsLoaded = false;
let followupsLoading = false;
let followupsPage = 1;
const FOLLOWUPS_PAGE_SIZE = 10;
let quotations = [];
let quotationsLoaded = false;
let quotationsLoading = false;
let quotationsPage = 1;
const QUOTATIONS_PAGE_SIZE = 10;
let userRecords = [];
let installationTeamRecords = [];
let usersLoaded = false;
let usersLoading = false;
let editingUserId = null;
let permissionScreens = [];
let rolePermissionRows = [];
let permissionsLoaded = false;
let activityRecords = [];
let activityLoaded = false;
let selectedBackupPayload = null;
let backupHistoryRecords = [];
let backupHistoryLoaded = false;
let systemSettingsLoaded = false;
let systemHealthSnapshot = null;
let syncRetentionObservabilitySnapshot = null;
let syncRetentionObservabilityError = "";
let syncRetentionObservabilityLoadedAt = 0;
let latestDiagnosticsReport = null;
let diagnosticsRunning = false;
let currentReportsSnapshot = null;
let customer360ActivityFilter = "all";
let currentCustomer360View = null;
let activeCustomerAnalyticsTab = "types";
let systemHealthLoading = false;
let systemHealthTimer = null;
let dailyTaskRecords = [];
let dailyTaskDefinitions = [];
let dailyOperationTargets = null;
let dailyManagerNote = null;
let employeeReportSettings = [];
let employeeTargetsDialogRows = [];
let dailyOperationsLoading = false;
let dailyOperationsCrmSnapshot = null;
let dailySuggestedSuggestionRows = [];
let dailySuggestedSuggestionProgress = { active: 0, completed: 0, total: 0 };
let dailySuggestedSuggestionsLoading = false;
let dailySuggestedSuggestionsError = "";
let pendingDailySuggestionCompletion = null;
let dailySuggestedTeamRows = [];
let dailySuggestedTeamLoading = false;
let dailySuggestedTeamError = "";
let dailyWhatsAppTemplate = { message_text: "", image_path: null, image_name: null, image_mime: null };
let dailyWhatsAppTemplatePendingFile = null;
let dailyWhatsAppTemplateRemoveImage = false;
let dailyWhatsAppTemplateLoading = false;
let dailyWhatsAppTemplatePreviewUrl = "";
let dailyAlerts = [];
let dailyAlertsLoading = false;
let dailyAlertPendingAction = null;
let dailyActivitySnapshot = null;
let dailyActivityLoading = false;
let dailyPerformanceSnapshot = null;
let dailyPerformanceLoading = false;
let dailyPerformanceDetailType = "tasks";
let dailyActivityReportRequested = false;
let dailyTasksReportRequested = false;


let editingId = null;
let editingFollowupId = null;
let editingQuotationId = null;

const views = {
  contractsReceipts:document.getElementById('contractsReceiptsView'),
  contractsRenewals:document.getElementById('contractsRenewalsView'),
  contractsSettlements:document.getElementById('contractsSettlementsView'),
  contractsTemplates:document.getElementById('contractsTemplatesView'),
  contractsSessions:document.getElementById('contractsSessionsView'),
  contractsReports:document.getElementById('contractsReportsView'),
  contractsSettings:document.getElementById('contractsSettingsView'),
  contractsDashboard:document.getElementById('contractsDashboardView'),
  contractsNew:document.getElementById('contractsNewView'),
  contractsList:document.getElementById('contractsListView'),
  daftraExecutive: document.getElementById("daftraExecutiveView"),
  daftraSales: document.getElementById("daftraSalesView"),
  daftraIssueInvoice: document.getElementById("daftraIssueInvoiceView"),
  daftraInventory: document.getElementById("daftraInventoryView"),
  daftraAnalytics: document.getElementById("daftraAnalyticsView"),
  daftraZatca: document.getElementById("daftraZatcaView"),
  daftraAlerts: document.getElementById("daftraAlertsView"),
  daftraCenter: document.getElementById("daftraCenterView"),
  daftraSettings: document.getElementById("daftraSettingsView"),
  obligations: document.getElementById("obligationsView"),
  dailyOperations: document.getElementById("dailyOperationsView"),
  dashboard: document.getElementById("dashboardView"),
  customers: document.getElementById("customersView"),
  followups: document.getElementById("followupsView"),
  quotations: document.getElementById("quotationsView"),
  salesInvoices: document.getElementById("salesInvoicesView"),
  representatives: document.getElementById("representativesView"),
  settings: document.getElementById("settingsView"),
  installationsOverview: document.getElementById("installationsOverviewView"),
  installationContactData: document.getElementById("installationContactDataView"),
  installationSettings: document.getElementById("installationSettingsView"),
  installationRequestNew: document.getElementById("installationRequestNewView"),
  installationRequests: document.getElementById("installationRequestsView"),
  installationSchedule: document.getElementById("installationScheduleView"),
  installationExecution: document.getElementById("installationExecutionView"),
  installationCompletion: document.getElementById("installationCompletionView"),
  installationExceptions: document.getElementById("installationExceptionsView"),
  installationReports: document.getElementById("installationReportsView"),
  appointmentDataImport: document.getElementById("appointmentDataImportView"),
  vehicleTreasury: document.getElementById("vehicleTreasuryView"),
  payrollManagement: document.getElementById("payrollManagementView"),
  salaryStatement: document.getElementById("salaryStatementView"),
  commissionManagement: document.getElementById("commissionManagementView"),
  commissionStatement: document.getElementById("commissionStatementView"),
  payrollReference: document.getElementById("payrollReferenceView"),
  seaVibePayrollManagement: document.getElementById("seaVibePayrollManagementView"),
  seaVibeSalaryStatement: document.getElementById("seaVibeSalaryStatementView"),
  seaVibeCommissionManagement: document.getElementById("seaVibeCommissionManagementView"),
  seaVibeCommissionStatement: document.getElementById("seaVibeCommissionStatementView"),
  seaVibePayrollReference: document.getElementById("seaVibePayrollReferenceView"),
  seaVibeTrips: document.getElementById("seaVibeTripsView"),
  seaVibeCustomers: document.getElementById("seaVibeCustomersView"),
  seaVibeTripNew: document.getElementById("seaVibeTripNewView"),
  seaVibeTripDetails: document.getElementById("seaVibeTripDetailsView"),
  seaVibeExpenseNew: document.getElementById("seaVibeExpenseNewView"),
  seaVibeGeneralExpenses: document.getElementById("seaVibeGeneralExpensesView"),
  seaVibeAssets: document.getElementById("seaVibeAssetsView"),
  seaVibeTreasury: document.getElementById("seaVibeTreasuryView"),
  seaVibeJournals: document.getElementById("seaVibeJournalsView"),
  seaVibeZawel: document.getElementById("seaVibeZawelView"),
  seaVibeFuel: document.getElementById("seaVibeFuelView"),
  seaVibeReference: document.getElementById("seaVibeReferenceView"),
  seaVibeAccountStatement: document.getElementById("seaVibeAccountStatementView"),
  seaVibeTrialBalance: document.getElementById("seaVibeTrialBalanceView"),
  seaVibeIncomeStatement: document.getElementById("seaVibeIncomeStatementView"),
  seaVibeBalanceSheet: document.getElementById("seaVibeBalanceSheetView"),
  seaVibeReports: document.getElementById("seaVibeReportsView"),
  users: document.getElementById("usersView"),
  permissions: document.getElementById("permissionsView"),
  activityLog: document.getElementById("activityLogView"),
  backups: document.getElementById("backupsView"),
  systemHealth: document.getElementById("systemHealthView"),
  reportsOverview: document.getElementById("reportsOverviewView"),
  customerReports: document.getElementById("customerReportsView"),
  advancedAnalytics: document.getElementById("advancedAnalyticsView"),
  servicesReports: document.getElementById("servicesReportsView"),
  salesReports: document.getElementById("salesReportsView"),
  carsTeamsReports: document.getElementById("carsTeamsReportsView"),
  dailyPerformanceReport: document.getElementById("dailyPerformanceReportView"),
  notificationCenter: document.getElementById("notificationCenterView"),
  translationCenter: document.getElementById("translationCenterView"),
  systemSettings: document.getElementById("systemSettingsView"),
  attachmentManagement: document.getElementById("attachmentManagementView"),
  aboutApp: document.getElementById("aboutAppView")
};

const SEA_VIBE_PAYROLL_VIEWS = Object.freeze([
  "seaVibePayrollManagement",
  "seaVibeSalaryStatement",
  "seaVibeCommissionManagement",
  "seaVibeCommissionStatement",
  "seaVibePayrollReference"
]);

const pageMeta = {
  contractsReceipts:["التحصيل والاستحقاقات","العقود والاشتراكات"],
  contractsRenewals:["تجديد العقود","العقود والاشتراكات"],
  contractsSettlements:["الإلغاءات والتسويات","العقود والاشتراكات"],
  contractsTemplates:["قوالب العقود والباقات","العقود والاشتراكات"],
  contractsSessions:["متابعة الجلسات","العقود والاشتراكات"],
  contractsReports:["تقارير العقود","العقود والاشتراكات"],
  contractsSettings:["إعدادات العقود","العقود والاشتراكات"],
  contractsDashboard:["لوحة تحكم العقود","العقود والاشتراكات"],
  contractsNew:["إنشاء عقد جديد","العقود والاشتراكات"],
  contractsList:["إدارة العقود","العقود والاشتراكات"],
  obligations: ["إدارة الالتزامات", "متابعة الاستحقاقات والسداد والتجديد الدوري"],
  dailyOperations: ["إدارة المهام اليومية", "مركز التشغيل اليومي للمندوبين"],
  dashboard: ["لوحة التحكم", "ملخص بيانات العملاء والمتابعة"],
  customers: ["العملاء", "إدارة بيانات العملاء والبحث والتصفية"],
  followups: ["المتابعات", "سجل التواصل والمتابعات القادمة لكل عميل"],
  quotations: ["عقود العملاء", "إدارة عقود العملاء وحالتها وقيمتها"],
  salesInvoices: ["فواتير المبيعات", "سجل الفواتير المرتبطة بالعقود والمواعيد"],
  representatives: ["مندوبو المبيعات", "قائمة مسؤولي متابعة العملاء"],
  settings: ["البيانات المرجعية", "مجالات الاهتمام وأسباب عدم البيع"],
  installationsOverview: ["إدارة المواعيد", "المواعيد والجدولة والتنفيذ الميداني"],
  installationContactData: ["appointments.contact.page.title", "appointments.contact.page.subtitle"],
  installationSettings: ["إعدادات المواعيد", "إعدادات التشغيل والمهلة والقيم الافتراضية"],
  installationRequestNew: ["إضافة موعد جديد", "إنشاء موعد بعقد أو بدونه"],
  installationRequests: ["المواعيد", "عرض ومتابعة وتعديل المواعيد"],
  installationSchedule: ["جدولة وتوزيع المواعيد", "تقويم التشغيل وإسناد الطلبات إلى الفنيين"],
  installationExecution: ["تنفيذ المواعيد", "تحديث حالات الزيارات الميدانية وتوثيق التنفيذ"],
  installationCompletion: ["تأكيد انتهاء المواعيد", "مراجعة واعتماد انتهاء الموعد وتحويله إلى فاتورة"],
  installationExceptions: ["الاستثناءات وإعادة الزيارة", "متابعة التعثر وجدولة الزيارات اللاحقة"],
  installationReports: ["تقارير المواعيد", "تحليل الإنتاجية والالتزام وأسباب التعثر"],
  appointmentDataImport: ["appointmentDataImport.title", "appointmentDataImport.note"],
  vehicleTreasury: ["خزينة السيارة", "متابعة أرصدة السيارات والإيرادات النقدية والمصروفات"],
  payrollManagement: ["إدارة الرواتب", "تجهيز واعتماد وصرف الرواتب الشهرية"],
  salaryStatement: ["كشف الراتب", "مراجعة واعتماد راتبك الحالي والرواتب السابقة"],
  commissionManagement: ["إدارة العمولات", "احتساب عمولات السيارات حسب الشرائح والأدوار"],
  commissionStatement: ["كشف العمولة", "تفاصيل عمولتك الحالية والعمولات السابقة"],
  payrollReference: ["البيانات المرجعية للرواتب", "تكويد الموظفين وربط المستخدمين والشرائح"],
  seaVibePayrollManagement: ["إدارة الرواتب SEA VIBE", "إدارة دورة رواتب موظفي SEA VIBE المستقلة"],
  seaVibeSalaryStatement: ["كشف الراتب SEA VIBE", "كشف راتب موظف SEA VIBE داخل النطاق المستقل"],
  seaVibeCommissionManagement: ["إدارة العمولات SEA VIBE", "إدارة مستحقات عمولات الرحلات لموظفي SEA VIBE والوسطاء"],
  seaVibeCommissionStatement: ["كشف العمولة SEA VIBE", "عرض مستحقات عمولات موظف SEA VIBE"],
  seaVibePayrollReference: ["البيانات المرجعية للرواتب SEA VIBE", "تكويد موظفي SEA VIBE ورواتبهم وربطهم بالمستخدمين"],
  seaVibeTrips: ["SEA VIBE — الرحلات", "إدارة الرحلات والقيم والمصروفات وصافي الربح"],
  seaVibeCustomers: ["عملاء SEA VIBE", "إدارة بيانات عملاء الرحلات بشكل مستقل"],
  seaVibeTripNew: ["إضافة رحلة SEA VIBE", "إنشاء أو تعديل رحلة وحساب رسوم تصريح الإبحار تلقائيًا"],
  seaVibeTripDetails: ["تفاصيل رحلة SEA VIBE", "بيانات الرحلة ومصروفاتها وحالتها المالية"],
  seaVibeExpenseNew: ["إضافة مصروف SEA VIBE", "إضافة مصروف عام أو مصروف رحلة أو مصروف أصل"],
  seaVibeGeneralExpenses: ["المصاريف العامة — SEA VIBE", "المصاريف التشغيلية غير المرتبطة برحلة أو أصل"],
  seaVibeAssets: ["أصول SEA VIBE", "إدارة الأصول والقيمة الرأسمالية الحالية"],
  seaVibeTreasury: ["الخزنة — SEA VIBE", "حركة إيرادات الرحلات والمصروفات النقدية"],
  seaVibeJournals: ["SEA VIBE — Journal Entries", "Create manual journal entries linked to the SEA VIBE chart of accounts."],
  seaVibeZawel: ["رصيد زاول — SEA VIBE", "شحن وخصم نقاط رسوم تصريح الإبحار"],
  seaVibeFuel: ["رصيد البنزين — SEA VIBE", "متابعة رصيد البنزين باللتر والقيمة وخصم تكلفة الرحلات تلقائيًا"],
  seaVibeReference: ["البيانات المرجعية — SEA VIBE", "إدارة المصروفات وأنواع الرحلات وطرق الدفع ورسوم التصريح"],
  seaVibeAccountStatement: ["SEA VIBE — كشف حساب", "استعراض حركة ورصيد أي حساب محاسبي خلال فترة محددة"],
  seaVibeTrialBalance: ["SEA VIBE — ميزان المراجعة", "مراجعة أرصدة وحركات الحسابات خلال فترة محددة"],
  seaVibeIncomeStatement: ["SEA VIBE — قائمة الدخل", "الإيرادات والمصروفات وصافي نتيجة الفترة"],
  seaVibeBalanceSheet: ["SEA VIBE — قائمة المركز المالي", "الأصول والالتزامات وحقوق الملكية حتى تاريخ محدد"],
  seaVibeReports: ["تقارير وتحليلات SEA VIBE", "متابعة إيرادات الرحلات والمصروفات وصافي الربح التشغيلي"],
  users: ["users.page.title", "users.page.note"],
  permissions: ["permissions.page.title", "permissions.page.note"],
  activityLog: ["activityLog.page.title", "activityLog.page.note"],
  backups: ["backups.page.title", "backups.page.note"],
  systemHealth: ["systemHealth.page.title", "systemHealth.page.note"],
  customerReports: ["customerReports.page.title", "customerReports.page.subtitle"],
  reportsOverview: ["reportsOverview.page.title", "reportsOverview.page.subtitle"],
  advancedAnalytics: ["advancedAnalytics.title", "advancedAnalytics.subtitle"],
  servicesReports: ["servicesReports.title", "servicesReports.subtitle"],
  salesReports: ["salesReports.page.title", "salesReports.page.subtitle"],
  carsTeamsReports: ["carsTeamsReports.title", "carsTeamsReports.subtitle"],
  dailyPerformanceReport: ["تقرير الأداء اليومي", "متابعة تنفيذ المهام والنشاط اليومي للموظفين"],
  notificationCenter: ["مركز الإشعارات", "إدارة الأحداث والمستلمين وقنوات الإشعار"],
  translationCenter: ["مركز الترجمه", "إدارة قاموس الترجمة المركزي ومراجعة تغطية الشاشات"],
  systemSettings: ["systemSettings.page.title", "systemSettings.page.note"],
  attachmentManagement: ["attachments.page.title", "attachments.page.note"],
  aboutApp: ["حول التطبيق", "معلومات الإصدار وحالة التحديثات"]
};

const PAGE_META_I18N_KEYS = Object.freeze({
  daftraExecutive: ["daftra.daftraExecutive.title", "daftra.foundation.subtitle"],
  daftraSales: ["daftra.daftraSales.title", "daftra.foundation.subtitle"],
  daftraIssueInvoice: ["daftra.daftraIssueInvoice.title", "daftra.foundation.subtitle"],
  daftraInventory: ["daftra.daftraInventory.title", "daftra.foundation.subtitle"],
  daftraAnalytics: ["daftra.daftraAnalytics.title", "daftra.foundation.subtitle"],
  daftraZatca: ["daftra.daftraZatca.title", "daftra.foundation.subtitle"],
  daftraAlerts: ["daftra.daftraAlerts.title", "daftra.foundation.subtitle"],
  daftraCenter: ["daftra.daftraCenter.title", "daftra.foundation.subtitle"],
  daftraSettings: ["daftra.daftraSettings.title", "daftra.settings.description"],
  users: pageMeta.users,
  permissions: pageMeta.permissions,
  activityLog: pageMeta.activityLog,
  backups: pageMeta.backups,
  systemHealth: pageMeta.systemHealth,
  systemSettings: pageMeta.systemSettings,
  attachmentManagement: pageMeta.attachmentManagement,
  aboutApp: ["aboutApp.page.title", "aboutApp.page.note"],
  reportsOverview: ["reportsOverview.page.title", "reportsOverview.page.subtitle"],
  advancedAnalytics: ["advancedAnalytics.title", "advancedAnalytics.subtitle"],
  servicesReports: ["servicesReports.title", "servicesReports.subtitle"],
  salesReports: ["salesReports.page.title", "salesReports.page.subtitle"],
  carsTeamsReports: ["carsTeamsReports.title", "carsTeamsReports.subtitle"],
  customerReports: ["customerReports.page.title", "customerReports.page.subtitle"],
  obligations: ["obligations.page.title", "obligations.page.subtitle"],
  dailyOperations: ["dailyOperations.page.title", "dailyOperations.page.subtitle"],
  dailyPerformanceReport: ["dailyPerformance.page.title", "dailyPerformance.page.subtitle"],
  dashboard: ["dashboard.page.title", "dashboard.page.subtitle"],
  representatives: ["representatives.page.title", "representatives.page.subtitle"],
  settings: ["referenceData.page.title", "referenceData.page.subtitle"],
  customers: ["customers.page.title", "customers.page.subtitle"],
  followups: ["followups.page.title", "followups.page.subtitle"],
  quotations: ["contracts.page.title", "contracts.page.subtitle"],
  salesInvoices: ["invoices.page.title", "invoices.page.subtitle"],
  installationsOverview: ["appointments.overview.page.title", "appointments.overview.page.subtitle"],
  installationContactData: ["appointments.contact.page.title", "appointments.contact.page.subtitle"],
  installationSettings: ["appointmentSettings.page.title", "appointmentSettings.page.subtitle"],
  installationRequestNew: ["appointmentNew.page.title", "appointmentNew.page.subtitle"],
  installationRequests: ["appointments.requests.title", "appointments.requests.page.subtitle"],
  installationSchedule: ["appointments.schedule.title", "appointments.schedule.page.subtitle"],
  installationExecution: ["execution.page.title", "execution.page.subtitle"],
  installationCompletion: ["appointments.completion.title", "appointments.completion.page.subtitle"],
  installationExceptions: ["appointments.exceptions.title", "appointments.exceptions.page.subtitle"],
  installationReports: ["appointments.reports.title", "appointments.reports.page.subtitle"],
  appointmentDataImport: ["appointmentDataImport.title", "appointmentDataImport.note"],
  vehicleTreasury: ["vehicleTreasury.page.title", "vehicleTreasury.page.subtitle"],
  payrollManagement: ["payroll.page.management.title", "payroll.page.management.subtitle"],
  salaryStatement: ["payroll.page.salaryStatement.title", "payroll.page.salaryStatement.subtitle"],
  commissionManagement: ["payroll.page.commissionManagement.title", "payroll.page.commissionManagement.subtitle"],
  commissionStatement: ["payroll.page.commissionStatement.title", "payroll.page.commissionStatement.subtitle"],
  payrollReference: ["payroll.page.reference.title", "payroll.page.reference.subtitle"],
  seaVibePayrollManagement: ["seaVibePayroll.page.management.title", "seaVibePayroll.page.management.subtitle"],
  seaVibeSalaryStatement: ["seaVibePayroll.page.salaryStatement.title", "seaVibePayroll.page.salaryStatement.subtitle"],
  seaVibeCommissionManagement: ["seaVibePayroll.page.commissionManagement.title", "seaVibePayroll.page.commissionManagement.subtitle"],
  seaVibeCommissionStatement: ["seaVibePayroll.page.commissionStatement.title", "seaVibePayroll.page.commissionStatement.subtitle"],
  seaVibePayrollReference: ["seaVibePayroll.page.reference.title", "seaVibePayroll.page.reference.subtitle"],
  seaVibeTrips: ["seaVibe.page.trips.title", "seaVibe.page.trips.subtitle"],
  seaVibeCustomers: ["seaVibe.page.customers.title", "seaVibe.page.customers.subtitle"],
  seaVibeTripNew: ["seaVibe.page.tripNew.title", "seaVibe.page.tripNew.subtitle"],
  seaVibeTripDetails: ["seaVibe.page.tripDetails.title", "seaVibe.page.tripDetails.subtitle"],
  seaVibeExpenseNew: ["seaVibe.page.expenseNew.title", "seaVibe.page.expenseNew.subtitle"],
  seaVibeGeneralExpenses: ["seaVibe.page.general.title", "seaVibe.page.general.subtitle"],
  seaVibeAssets: ["seaVibe.page.assets.title", "seaVibe.page.assets.subtitle"],
  seaVibeTreasury: ["seaVibe.page.treasury.title", "seaVibe.page.treasury.subtitle"],
  seaVibeJournals: ["seaVibe.page.journals.title", "seaVibe.page.journals.subtitle"],
  seaVibeZawel: ["seaVibe.page.zawel.title", "seaVibe.page.zawel.subtitle"],
  seaVibeFuel: ["seaVibe.page.fuel.title", "seaVibe.page.fuel.subtitle"],
  seaVibeReference: ["seaVibe.page.reference.title", "seaVibe.page.reference.subtitle"],
  seaVibeAccountStatement: ["seaVibe.page.accountStatement.title", "seaVibe.page.accountStatement.subtitle"],
  seaVibeTrialBalance: ["seaVibe.page.trialBalance.title", "seaVibe.page.trialBalance.subtitle"],
  seaVibeIncomeStatement: ["seaVibe.page.incomeStatement.title", "seaVibe.page.incomeStatement.subtitle"],
  seaVibeBalanceSheet: ["seaVibe.page.balanceSheet.title", "seaVibe.page.balanceSheet.subtitle"],
  seaVibeReports: ["seaVibe.page.reports.title", "seaVibe.page.reports.subtitle"],
  notificationCenter: ["shared.notifications.center.title", "shared.notifications.center.pageSubtitle"],
  translationCenter: ["translationCenter.page.title", "translationCenter.page.subtitle"]
});

function resolvePageMeta(viewKey) {
  const key = String(viewKey || "dashboard");
  const localizationKeys = PAGE_META_I18N_KEYS[key];
  if (localizationKeys) return localizationKeys.map(item => l1T(item));
  return pageMeta[key] || pageMeta.dashboard;
}

function renderActivePageMeta(viewKey = activeViewKey || "dashboard") {
  const meta = resolvePageMeta(viewKey);
  const titleNode = document.getElementById("pageTitle");
  const subtitleNode = document.getElementById("pageSubtitle");
  if (titleNode) {
    titleNode.textContent = meta?.[0] || "";
    titleNode.dataset.petatoeActiveView = String(viewKey || "dashboard");
  }
  if (subtitleNode) {
    subtitleNode.textContent = meta?.[1] || "";
    subtitleNode.dataset.petatoeActiveView = String(viewKey || "dashboard");
  }
}


function loadCustomers() {
  return [];
}



function loadQuotations() {
  return [];
}

function saveQuotations() {
  // Quotations use Supabase as the only production data source from Phase 10.
}

function nextQuotationCode() {
  const year = new Date().getFullYear();
  const max = quotations.reduce((highest, item) => {
    const match = String(item.code).match(/(\d+)$/);
    const value = match ? Number(match[1]) : 0;
    return Math.max(highest, value);
  }, 0);
  return `Q-${year}-${String(max + 1).padStart(3, "0")}`;
}

function canonicalQuotationStatus(status) {
  const value = String(status || "").trim();
  if (["قيد التنفيذ", "مقبول", "مرفوض"].includes(value)) return value;
  if (["تحت التجهيز", "تم الإرسال", "تحت المراجعة"].includes(value)) return "قيد التنفيذ";
  if (value === "ملغي") return "مرفوض";
  return "قيد التنفيذ";
}

function quotationStatusClass(status) {
  return {
    "قيد التنفيذ": "review",
    "مقبول": "accepted",
    "مرفوض": "rejected"
  }[canonicalQuotationStatus(status)] || "review";
}

function formatCurrency(value) {
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "SAR",
    currencyDisplay: "code",
    maximumFractionDigits: 2
  }).format(Number(value || 0));
}


function loadFollowups() {
  return [];
}

function saveFollowups() {
  // Follow-ups use Supabase as the only production data source from Phase 09.
}

function todayIso() {
  return new Date().toISOString().slice(0, 10);
}

function followupStatus(item) {
  if (item.completed) return "completed";
  if (!item.nextFollowupDate) return "upcoming";
  const today = todayIso();
  if (item.nextFollowupDate === today) return "today";
  if (item.nextFollowupDate < today) return "overdue";
  return "upcoming";
}

function statusLabel(status) {
  const map = {
    today: ["followups.status.today","اليوم"],
    overdue: ["followups.status.overdue","متأخرة"],
    upcoming: ["followups.status.upcoming","قادمة"],
    completed: ["followups.status.completed","مكتملة"]
  };
  return map[status] ? customerT(map[status][0], map[status][1]) : status;
}
function followupMethodLabel(value) {
  const map={"اتصال":"followups.method.call","واتساب":"followups.method.whatsapp","زيارة":"followups.method.visit","بريد إلكتروني":"followups.method.email","اجتماع":"followups.method.meeting"};
  return map[value]?customerT(map[value],value):String(value||"");
}
function followupResultLabel(value) {
  const map={"تم التواصل":"followups.result.contacted","لم يتم الرد":"followups.result.noAnswer","طلب عقد":"followups.result.requestContract","تم إرسال عقد":"followups.result.sentContract","تفاوض":"followups.result.negotiation","تم البيع":"followups.result.sold","لم يتم البيع":"followups.result.notSold","مؤجل":"followups.result.deferred"};
  return map[value]?customerT(map[value],value):String(value||"");
}
function quotationStatusLabel(value) {
  const canonical=canonicalQuotationStatus(value);
  const map={"قيد التنفيذ":"contracts.status.inProgress","مقبول":"contracts.status.accepted","مرفوض":"contracts.status.rejected"};
  return map[canonical]?customerT(map[canonical],canonical):canonical;
}

function saveCustomers() {
  // Customers use Supabase as the only production data source from Phase 08.
}


function normalizePhone(value) {
  let phone = String(value || "").replace(/\D/g, "");

  if (phone.startsWith("00966")) phone = phone.slice(5);
  else if (phone.startsWith("966")) phone = phone.slice(3);

  if (phone.startsWith("5") && phone.length === 9) {
    phone = `0${phone}`;
  }

  return phone;
}

function isValidSaudiMobile(value) {
  return /^05\d{8}$/.test(normalizePhone(value));
}

async function findCustomerByPhone(phone, excludeId = null) {
  const normalized = normalizePhone(phone);
  if (navigator.onLine === false) {
    return customers.find(customer =>
      String(customer.id) !== String(excludeId || "")
      && normalizePhone(customer.phone) === normalized
    ) || null;
  }
  return window.CustomersService.findByPhone(normalized, excludeId);
}

function customerPhoneOwnershipDetails(customer) {
  if (!customer) return null;
  return {
    id: customer.id || "",
    name: customer.customer_name || customer.name || customerT("customers.unnamed","عميل غير مسمى"),
    phone: normalizePhone(customer.phone || ""),
    canAccess: customer.can_access !== false && customer.outside_scope !== true
  };
}

function duplicateCustomerWarningMessage(customer, phone) {
  const details=customerPhoneOwnershipDetails(customer);
  if(!details)return customerT("crmService.customers.phoneOwnership.conflict","رقم الجوال مستخدم بالفعل لعميل آخر.");
  return customerT("customers.phoneOwnership.conflictWithCustomer","لا يمكن إضافة العميل. رقم الجوال {phone} مرتبط بالعميل «{name}».",{phone:normalizePhone(phone),name:details.name});
}

function nextCustomerId() {
  const max = customers.reduce((highest, customer) => {
    const value = Number(String(customer.id).replace(/\D/g, "")) || 0;
    return Math.max(highest, value);
  }, 0);
  return `C${String(max + 1).padStart(6, "0")}`;
}

function replaceSelectOptions(select, options, placeholder = null, selectedValue = null) {
  if (!select) return;
  select.innerHTML = "";
  if (placeholder) select.add(new Option(placeholder, ""));
  options.forEach(option => select.add(new Option(option.label, option.value)));
  if (selectedValue !== null && [...select.options].some(option => option.value === selectedValue)) {
    select.value = selectedValue;
  }
}



function normalizeQuotationCustomerSearch(value) {
  return String(value || "")
    .normalize("NFKD")
    .replace(/[\u064B-\u065F\u0670\u06D6-\u06ED]/g, "")
    .replace(/[أإآ]/g, "ا")
    .replace(/ة/g, "ه")
    .replace(/ى/g, "ي")
    .toLowerCase()
    .replace(/\s+/g, " ")
    .trim();
}

function quotationCustomerDisplay(customer) {
  if (!customer) return "";
  const details = [customer.phone, customer.customerNumber].filter(Boolean).join(" · ");
  return details ? `${customer.name} — ${details}` : customer.name;
}

function selectedQuotationCustomer() {
  const select = document.getElementById("quotationCustomer");
  return customers.find(customer => String(customer.id) === String(select?.value || "")) || null;
}

function closeQuotationCustomerOptions() {
  const wrapper = document.getElementById("quotationCustomerCombobox");
  const input = document.getElementById("quotationCustomerSearch");
  const options = document.getElementById("quotationCustomerOptions");
  if (!wrapper || !input || !options) return;
  wrapper.dataset.open = "false";
  input.setAttribute("aria-expanded", "false");
  options.classList.add("hidden");
}

function renderQuotationCustomerOptions(query = "") {
  const options = document.getElementById("quotationCustomerOptions");
  if (!options) return;

  const normalizedQuery = normalizeQuotationCustomerSearch(query);
  const digitQuery = String(query || "").replace(/\D/g, "");
  const currentValue = document.getElementById("quotationCustomer")?.value || "";

  const ranked = customers
    .map(customer => {
      const name = normalizeQuotationCustomerSearch(customer.name);
      const phone = String(customer.phone || "").replace(/\D/g, "");
      const code = normalizeQuotationCustomerSearch(customer.customerNumber);
      let rank = 99;

      if (!normalizedQuery && !digitQuery) rank = 10;
      else if (name === normalizedQuery || phone === digitQuery || code === normalizedQuery) rank = 0;
      else if (name.startsWith(normalizedQuery) || (digitQuery && phone.startsWith(digitQuery)) || code.startsWith(normalizedQuery)) rank = 1;
      else if (name.includes(normalizedQuery) || (digitQuery && phone.includes(digitQuery)) || code.includes(normalizedQuery)) rank = 2;

      return { customer, rank };
    })
    .filter(item => item.rank < 99)
    .sort((a, b) => a.rank - b.rank || String(a.customer.name || "").localeCompare(String(b.customer.name || ""), "ar"))
    .slice(0, 80);

  if (!ranked.length) {
    options.innerHTML = `<div class="searchable-select-empty">${escapeHtml(customerT("crmService.customers.search.noResults","لا توجد نتائج مطابقة."))}</div>`;
    return;
  }

  options.innerHTML = ranked.map(({ customer }) => {
    const isSelected = String(customer.id) === String(currentValue);
    return `
      <button
        type="button"
        class="searchable-select-option${isSelected ? " is-selected" : ""}"
        role="option"
        aria-selected="${isSelected ? "true" : "false"}"
        data-quotation-customer-id="${escapeHtml(String(customer.id))}"
      >
        <strong>${escapeHtml(customer.name || customerT("customers.unnamed","عميل بدون اسم"))}</strong>
        <span>${escapeHtml(customer.phone || customerT("customers.noMobile","بدون رقم جوال"))}${customer.customerNumber ? ` · ${escapeHtml(customer.customerNumber)}` : ""}</span>
      </button>
    `;
  }).join("");
}

function openQuotationCustomerOptions() {
  const wrapper = document.getElementById("quotationCustomerCombobox");
  const input = document.getElementById("quotationCustomerSearch");
  const options = document.getElementById("quotationCustomerOptions");
  if (!wrapper || !input || !options) return;
  renderQuotationCustomerOptions(input.value);
  wrapper.dataset.open = "true";
  input.setAttribute("aria-expanded", "true");
  options.classList.remove("hidden");
}

function setQuotationCustomerSelection(customerId, { close = true } = {}) {
  const select = document.getElementById("quotationCustomer");
  const input = document.getElementById("quotationCustomerSearch");
  if (!select || !input) return;

  const customer = customers.find(item => String(item.id) === String(customerId || "")) || null;
  select.value = customer ? String(customer.id) : "";
  input.value = customer ? quotationCustomerDisplay(customer) : "";
  input.dataset.selectedCustomerId = customer ? String(customer.id) : "";
  input.setCustomValidity(customer ? "" : customerT("crmService.customers.search.selectValid","اختر قيمة صحيحة من القائمة."));
  renderQuotationCustomerOptions("");
  if (close) closeQuotationCustomerOptions();
}

function syncQuotationCustomerSearchFromSelect() {
  const select = document.getElementById("quotationCustomer");
  setQuotationCustomerSelection(select?.value || "", { close: true });
}

function getSelectedCustomerInterestIds() {
  const select = document.getElementById("customerInterest");
  if (!select) return [];
  return [...select.selectedOptions].map(option => option.value);
}

function updateCustomerInterestDropdownSummary() {
  const select = document.getElementById("customerInterest");
  const text = document.getElementById("customerInterestDropdownText");
  const count = document.getElementById("customerInterestSelectedCount");
  const trigger = document.getElementById("customerInterestDropdownButton");
  if (!select || !text || !count || !trigger) return;

  const selectedOptions = [...select.selectedOptions];
  const selectedLabels = selectedOptions.map(option => option.textContent.trim());
  const selectedCount = selectedLabels.length;

  count.textContent = customerT("crmService.customers.interests.selectedCount","تم اختيار {count}",{count:selectedCount});
  trigger.classList.toggle("has-selection", selectedCount > 0);

  if (!selectedCount) {
    text.textContent = customerT("crmService.customers.interests.choose","اختر مجال الاهتمام");
    trigger.title = "";
  } else if (selectedCount <= 2) {
    text.textContent = selectedLabels.join(customerT("shared.separator.comma","، "));
    trigger.title = selectedLabels.join(customerT("shared.separator.comma","، "));
  } else {
    text.textContent = `${selectedLabels[0]} +${selectedCount - 1}`;
    trigger.title = selectedLabels.join(customerT("shared.separator.comma","، "));
  }
}

function syncCustomerInterestCheckboxes() {
  const select = document.getElementById("customerInterest");
  const optionsContainer = document.getElementById("customerInterestOptions");
  if (!select || !optionsContainer) return;

  const selectedIds = new Set(getSelectedCustomerInterestIds());
  optionsContainer.querySelectorAll('input[type="checkbox"][data-interest-id]').forEach(checkbox => {
    checkbox.checked = selectedIds.has(checkbox.dataset.interestId);
    checkbox.closest(".checkbox-dropdown-option")?.classList.toggle("selected", checkbox.checked);
  });

  updateCustomerInterestDropdownSummary();
}

function renderCustomerInterestDropdownOptions() {
  const select = document.getElementById("customerInterest");
  const optionsContainer = document.getElementById("customerInterestOptions");
  const searchInput = document.getElementById("customerInterestSearch");
  if (!select || !optionsContainer) return;

  const query = (searchInput?.value || "").trim().toLowerCase();
  const options = [...select.options].filter(option =>
    !query || option.textContent.toLowerCase().includes(query)
  );

  if (!options.length) {
    optionsContainer.innerHTML = `<div class="checkbox-dropdown-empty">${escapeHtml(customerT("crmService.customers.interests.noResults","لا توجد نتائج مطابقة."))}</div>`;
    updateCustomerInterestDropdownSummary();
    return;
  }

  optionsContainer.innerHTML = options.map(option => `
    <label class="checkbox-dropdown-option${option.selected ? " selected" : ""}">
      <input
        type="checkbox"
        data-interest-id="${escapeHtml(option.value)}"
        ${option.selected ? "checked" : ""}
      >
      <span>${escapeHtml(option.textContent)}</span>
    </label>
  `).join("");

  optionsContainer.querySelectorAll('input[type="checkbox"][data-interest-id]').forEach(checkbox => {
    checkbox.addEventListener("change", () => {
      const nativeOption = [...select.options].find(option => option.value === checkbox.dataset.interestId);
      if (nativeOption) nativeOption.selected = checkbox.checked;
      checkbox.closest(".checkbox-dropdown-option")?.classList.toggle("selected", checkbox.checked);
      select.dispatchEvent(new Event("change", { bubbles: true }));
      updateCustomerInterestDropdownSummary();
    });
  });

  updateCustomerInterestDropdownSummary();
}

function setCustomerInterestDropdownOpen(isOpen) {
  const dropdown = document.getElementById("customerInterestDropdown");
  const menu = document.getElementById("customerInterestDropdownMenu");
  const trigger = document.getElementById("customerInterestDropdownButton");
  const search = document.getElementById("customerInterestSearch");
  if (!dropdown || !menu || !trigger) return;

  dropdown.classList.toggle("open", isOpen);
  menu.classList.toggle("hidden", !isOpen);
  trigger.setAttribute("aria-expanded", String(isOpen));

  if (isOpen) {
    renderCustomerInterestDropdownOptions();
    requestAnimationFrame(() => search?.focus());
  } else if (search) {
    search.value = "";
  }
}

function initializeCustomerInterestDropdown() {
  const dropdown = document.getElementById("customerInterestDropdown");
  const trigger = document.getElementById("customerInterestDropdownButton");
  const search = document.getElementById("customerInterestSearch");
  const selectAll = document.getElementById("customerInterestSelectAll");
  const clearAll = document.getElementById("customerInterestClearAll");
  const select = document.getElementById("customerInterest");
  if (!dropdown || !trigger || !select || dropdown.dataset.initialized === "true") return;

  dropdown.dataset.initialized = "true";

  trigger.addEventListener("click", () => {
    setCustomerInterestDropdownOpen(trigger.getAttribute("aria-expanded") !== "true");
  });

  search?.addEventListener("input", renderCustomerInterestDropdownOptions);

  selectAll?.addEventListener("click", () => {
    const query = (search?.value || "").trim().toLowerCase();
    [...select.options].forEach(option => {
      if (!query || option.textContent.toLowerCase().includes(query)) {
        option.selected = true;
      }
    });
    select.dispatchEvent(new Event("change", { bubbles: true }));
    renderCustomerInterestDropdownOptions();
  });

  clearAll?.addEventListener("click", () => {
    const query = (search?.value || "").trim().toLowerCase();
    [...select.options].forEach(option => {
      if (!query || option.textContent.toLowerCase().includes(query)) {
        option.selected = false;
      }
    });
    select.dispatchEvent(new Event("change", { bubbles: true }));
    renderCustomerInterestDropdownOptions();
  });

  select.addEventListener("change", syncCustomerInterestCheckboxes);

  document.addEventListener("click", event => {
    if (!dropdown.contains(event.target)) {
      setCustomerInterestDropdownOpen(false);
    }
  });

  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && trigger.getAttribute("aria-expanded") === "true") {
      setCustomerInterestDropdownOpen(false);
      trigger.focus();
    }
  });

  updateCustomerInterestDropdownSummary();
}

function referencePlaceholderLabel(id) {
  const labels = {
    interestFilter: ["shared.filter.allInterests", "كل مجالات الاهتمام"],
    dashboardInterestFilter: ["shared.filter.allInterests", "كل مجالات الاهتمام"],
    repFilter: ["dashboard.filter.allReps", "كل المندوبين"],
    dashboardRepFilter: ["dashboard.filter.allReps", "كل المندوبين"],
    dailyAlertsRepresentativeFilter: ["dashboard.filter.allReps", "كل المندوبين"],
    followupRepFilter: ["followups.filter.allReps", "كل المندوبين"],
    quotationRepFilter: ["contracts.filter.allReps", "كل المندوبين"],
    noSaleReason: ["followups.dialog.noSaleReasonNone", "بدون سبب"],
    followupNoSaleReason: ["followups.dialog.noSaleReasonNone", "بدون سبب"],
    quotationRejectionReason: ["contracts.dialog.rejectionReasonChoose", "اختر سبب الرفض"]
  };
  const entry = labels[id];
  return entry ? customerT(entry[0], entry[1]) : "";
}

function refreshReferenceLocalizationLabels() {
  [
    "interestFilter", "dashboardInterestFilter", "repFilter", "dashboardRepFilter",
    "dailyAlertsRepresentativeFilter", "followupRepFilter", "quotationRepFilter",
    "noSaleReason", "followupNoSaleReason", "quotationRejectionReason"
  ].forEach(id => {
    const select = document.getElementById(id);
    const option = select ? [...select.options].find(item => item.value === "") : null;
    if (option) option.textContent = referencePlaceholderLabel(id);
  });
}

function refreshReferenceOptions() {
  interests = interestRecords.filter(item => item.is_active).map(item => item.name);
  noSaleReasons = reasonRecords.filter(item => item.is_active).map(item => item.name);
  representatives = representativeRecords
    .filter(item => item.is_active)
    .map(item => ({
      id: item.representative_code,
      uuid: item.id,
      name: item.full_name,
      phone: item.phone || "",
      email: item.email || ""
    }));

  const current = {
    interestFilter: document.getElementById("interestFilter")?.value || "",
    repFilter: document.getElementById("repFilter")?.value || "",
    followupRepFilter: document.getElementById("followupRepFilter")?.value || "",
    quotationRepFilter: document.getElementById("quotationRepFilter")?.value || "",
    dashboardRepFilter: document.getElementById("dashboardRepFilter")?.value || "",
    dashboardInterestFilter: document.getElementById("dashboardInterestFilter")?.value || "",
    dailyAlertsRepresentativeFilter: document.getElementById("dailyAlertsRepresentativeFilter")?.value || ""
  };

  replaceSelectOptions(
    document.getElementById("interestFilter"),
    interests.map(value => ({ label: value, value })),
    referencePlaceholderLabel("interestFilter"),
    current.interestFilter
  );

  const customerInterestSelect = document.getElementById("customerInterest");
  const currentCustomerInterestIds = customerInterestSelect
    ? [...customerInterestSelect.selectedOptions].map(option => option.value)
    : [];

  replaceSelectOptions(
    customerInterestSelect,
    interestRecords
      .filter(item => item.is_active)
      .map(item => ({ label: item.name, value: item.id }))
  );

  if (customerInterestSelect) {
    [...customerInterestSelect.options].forEach(option => {
      option.selected = currentCustomerInterestIds.includes(option.value);
    });
  }

  initializeCustomerInterestDropdown();
  renderCustomerInterestDropdownOptions();

  ["repFilter", "followupRepFilter", "quotationRepFilter", "dashboardRepFilter"].forEach(id => {
    replaceSelectOptions(
      document.getElementById(id),
      representatives.map(rep => ({ label: rep.name, value: rep.name })),
      referencePlaceholderLabel(id),
      current[id]
    );
  });

  replaceSelectOptions(
    document.getElementById("dailyAlertsRepresentativeFilter"),
    representatives.map(rep => ({ label: rep.name, value: rep.uuid })),
    referencePlaceholderLabel("dailyAlertsRepresentativeFilter"),
    current.dailyAlertsRepresentativeFilter
  );

  const authProfile = window.CustomerAuth?.getState?.().profile;
  const canonicalDataScope = window.KYUMDataAccessScope?.current?.(authProfile?.id);
  const customerRepresentativeOptions = window.KYUMDataAccessScope?.filterRepresentatives
    ? window.KYUMDataAccessScope.filterRepresentatives(representatives, canonicalDataScope)
    : representatives;

  replaceSelectOptions(
    document.getElementById("customerRepresentative"),
    customerRepresentativeOptions.map(rep => ({ label: rep.name, value: rep.uuid }))
  );
  const followupRepresentativeOptions = [...customerRepresentativeOptions];

  replaceSelectOptions(
    document.getElementById("followupRepresentative"),
    followupRepresentativeOptions.map(rep => ({ label: rep.name, value: rep.uuid }))
  );
  const quotationRepresentativeOptions = [...customerRepresentativeOptions];

  replaceSelectOptions(
    document.getElementById("quotationRepresentative"),
    quotationRepresentativeOptions.map(rep => ({ label: rep.name, value: rep.uuid }))
  );

  replaceSelectOptions(
    document.getElementById("noSaleReason"),
    reasonRecords
      .filter(item => item.is_active)
      .map(item => ({ label: item.name, value: item.id })),
    referencePlaceholderLabel("noSaleReason"),
    ""
  );
  replaceSelectOptions(
    document.getElementById("followupNoSaleReason"),
    reasonRecords
      .filter(item => item.is_active)
      .map(item => ({ label: item.name, value: item.id })),
    referencePlaceholderLabel("followupNoSaleReason"),
    ""
  );
  replaceSelectOptions(
    document.getElementById("quotationRejectionReason"),
    reasonRecords
      .filter(item => item.is_active)
      .map(item => ({ label: item.name, value: item.id })),
    referencePlaceholderLabel("quotationRejectionReason"),
    ""
  );

  replaceSelectOptions(
    document.getElementById("dashboardInterestFilter"),
    interests.map(value => ({ label: value, value })),
    referencePlaceholderLabel("dashboardInterestFilter"),
    current.dashboardInterestFilter
  );

  const customerOptions = customers.map(customer => ({
    label: `${customer.name} — ${customer.phone}`,
    value: customer.id
  }));
  replaceSelectOptions(document.getElementById("followupCustomer"), customerOptions);
  replaceSelectOptions(document.getElementById("quotationCustomer"), customerOptions);
  syncQuotationCustomerSearchFromSelect();

  renderReferenceData();
  syncReferenceDataPanel();
  renderRepresentatives();
}

function showDataStatus(id, message = "", type = "info") {
  const element = document.getElementById(id);
  if (!element) return;
  element.textContent = message;
  element.className = message ? `data-status ${type}` : "data-status hidden";
}


function formatOfflineCacheStatus(status) {
  if (!status || status.source !== "cache") return "";
  const updatedAt = Number(status.metadata?.updatedAt || 0);
  if (!updatedAt) return status.stale ? customerT("shared.cache.local","يتم عرض آخر بيانات محفوظة محليًا.") : "";
  const minutes = Math.max(0, Math.floor((Date.now() - updatedAt) / 60000));
  if (minutes < 1) return customerT("shared.cache.lessMinute","يتم عرض بيانات محفوظة محليًا — آخر مزامنة منذ أقل من دقيقة.");
  if (minutes < 60) return customerT("shared.cache.minutes",`يتم عرض بيانات محفوظة محليًا — آخر مزامنة منذ ${minutes} دقيقة.`,{count:minutes});
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return customerT("shared.cache.hours",`يتم عرض بيانات محفوظة محليًا — آخر مزامنة منذ ${hours} ساعة.`,{count:hours});
  const days = Math.floor(hours / 24);
  return customerT("shared.cache.days",`يتم عرض بيانات محفوظة محليًا — آخر مزامنة منذ ${days} يوم.`,{count:days});
}

function applyReferenceCacheUpdate(event) {
  const detail = event?.detail || {};
  const key = String(detail.key || "");
  const data = Array.isArray(detail.data) ? detail.data : null;
  if (!data) return;

  if (key === "sales_representatives:all") representativeRecords = data;
  else if (key === "interest_categories:all") interestRecords = data;
  else if (key === "no_sale_reasons:all") reasonRecords = data;
  else return;

  referenceDataLoaded = true;
  referenceDataLoadedAt = Date.now();
  refreshReferenceOptions();
}

window.addEventListener("kyum-reference-cache-updated", applyReferenceCacheUpdate);

function applyCustomerCacheUpdate(event) {
  const rows = event?.detail?.data;
  if (!Array.isArray(rows)) return;

  customers = rows;
  customersLoaded = true;
  customersPage = 1;
  showDataStatus("customersStatus", "");
  refreshReferenceOptions();
  renderCustomers();
  renderReferenceCustomers();
  renderDashboard();
  renderRepresentatives();
  if (activeViewKey === "salesReports") window.SalesReportsUI?.render?.();
}

window.addEventListener("kyum-customer-cache-updated", applyCustomerCacheUpdate);

function applyFollowupCacheUpdate(event) {
  const rows = event?.detail?.data;
  if (!Array.isArray(rows)) return;

  followups = rows;
  followupsLoaded = true;
  followupsPage = 1;
  showDataStatus("followupsStatus", "");
  renderFollowups();
  renderDashboard();
}

window.addEventListener("kyum-followup-cache-updated", applyFollowupCacheUpdate);

function applyQuotationCacheUpdate(event) {
  const rows = event?.detail?.data;
  if (!Array.isArray(rows)) return;

  quotations = rows;
  quotationsLoaded = true;
  quotationsPage = 1;
  showDataStatus("quotationsStatus", "");
  renderQuotations();
  renderCustomers();
  renderDashboard();
}

window.addEventListener("kyum-quotation-cache-updated", applyQuotationCacheUpdate);

let crmDeleteTerminalRefreshTimer = 0;
function handleCrmDeleteQueueTerminalState(event) {
  const operation = event?.detail?.operation;
  if (!operation || operation.action !== "delete") return;
  if (!["customers", "followups", "quotations"].includes(operation.entity)) return;
  if (!["conflict", "failed"].includes(operation.status)) return;
  if (navigator.onLine === false) return;

  window.clearTimeout(crmDeleteTerminalRefreshTimer);
  crmDeleteTerminalRefreshTimer = window.setTimeout(async () => {
    try {
      if (operation.entity === "customers") {
        await Promise.allSettled([
          loadCustomersFromSupabase(true),
          loadFollowupsFromSupabase(true),
          loadQuotationsFromSupabase(true)
        ]);
        return;
      }
      if (operation.entity === "followups") {
        await loadFollowupsFromSupabase(true);
        return;
      }
      await loadQuotationsFromSupabase(true);
    } catch (error) {
      console.warn("CRM delete terminal-state refresh failed:", error);
    }
  }, 50);
}

window.addEventListener("kyum-offline-operation-updated", handleCrmDeleteQueueTerminalState);

function applyDailyOperationsCacheUpdate(event) {
  const detail = event?.detail || {};
  const workDate = detail.workDate || window.DailyOperationsService?.todayIso?.();
  if (workDate && workDate !== window.DailyOperationsService?.todayIso?.() && workDate !== "global") return;

  if (detail.type === "definitions" && Array.isArray(detail.data)) {
    dailyTaskDefinitions = detail.data;
  } else if (detail.type === "completions" && Array.isArray(detail.data)) {
    dailyTaskRecords = detail.data;
  } else if (detail.type === "targets" && detail.data) {
    dailyOperationTargets = detail.data;
  } else if (detail.type === "manager-note") {
    dailyManagerNote = detail.data || null;
  } else if (detail.type === "permission-crm:dailyOperations" && detail.data && typeof detail.data === "object") {
    dailyOperationsCrmSnapshot = detail.data;
  } else {
    return;
  }

  renderDailyOperations();
}

window.addEventListener("kyum-daily-operations-cache-updated", applyDailyOperationsCacheUpdate);
window.addEventListener("kyum-offline-read-updated", event => {
  const detail = event?.detail || {};
  const selectedDate = dailyPerformanceSelectedDate?.();
  if (detail.key === `daily-performance:${selectedDate}` && detail.data) {
    dailyPerformanceSnapshot = detail.data;
    populateDailyPerformanceEmployees();
    populateDailyTasksEmployees();
    resetDailyTasksReportView();
    dailyActivityReportRequested = false;
    renderDailyPerformanceReport();
  }
  if (detail.key === `daily-activity:${selectedDate}` && detail.data) {
    dailyActivitySnapshot = detail.data;
    populateDailyActivityEmployees();
    renderDailyAttendance();
    dailyActivityReportRequested = false;
    renderDailyActivityTimeline();
  }

  const dailySuggestionsDate = window.DailySuggestionsService?.riyadhDate?.() || dailyLocalDate();
  const dailySuggestionsUserId = window.CustomerAuth?.getState?.().user?.id || null;
  if (dailySuggestionsUserId
    && detail.key === `daily-suggestions:${dailySuggestionsDate}:${dailySuggestionsUserId}`
    && detail.data
    && typeof detail.data === "object") {
    dailySuggestedSuggestionRows = Array.isArray(detail.data.rows) ? detail.data.rows : [];
    dailySuggestedSuggestionProgress = detail.data.progress || dailySuggestedSuggestionProgress;
    dailySuggestedSuggestionsError = "";
    renderDailySuggestedCustomers();
  }
  if (detail.key === `daily-suggestions-team:${dailySuggestionsDate}` && Array.isArray(detail.data)) {
    dailySuggestedTeamRows = detail.data;
    dailySuggestedTeamError = "";
    renderDailySuggestedTeam();
  }
});

window.addEventListener("kyum-daily-derived-invalidated", event => {
  const workDate = event?.detail?.workDate;
  const reportView = document.getElementById("dailyPerformanceReport");
  if (workDate === dailyPerformanceSelectedDate?.() && reportView && !reportView.classList.contains("hidden")) {
    loadDailyPerformanceReport(true);
  }
});

let cacheDependencyRefreshTimer = null;
window.addEventListener("kyum-cache-dependencies-invalidated", event => {
  const detail = event?.detail || {};
  clearTimeout(cacheDependencyRefreshTimer);
  cacheDependencyRefreshTimer = setTimeout(() => {
    const selectedDate = dailyPerformanceSelectedDate?.();
    const sameDate = !detail.workDate || detail.workDate === selectedDate;
    const prefixes = Array.isArray(detail.prefixes) ? detail.prefixes : [];

    if (sameDate && prefixes.some(prefix => prefix.startsWith("daily-performance:"))) {
      const view = document.getElementById("dailyPerformanceReportView");
      if (view && !view.classList.contains("hidden")) loadDailyPerformanceReport(true);
    }
    if (sameDate && prefixes.some(prefix => prefix.startsWith("daily-activity:"))) {
      const view = document.getElementById("dailyActivityReportView");
      if (view && !view.classList.contains("hidden")) loadDailyActivityReport?.(true);
    }
    if (prefixes.some(prefix => prefix.startsWith("daily-suggestions:"))) {
      const dailyView = document.getElementById("dailyOperationsView");
      if (dailyView && !dailyView.classList.contains("hidden")) loadDailySuggestedCustomers(true);
    }
    if (detail.entity === "customers" || detail.entity === "followups" || detail.entity === "quotations") {
      renderDashboard();
    }
  }, 120);
});

let customerRegionCatalog = [];
let customerCityCatalog = [];
let customerDistrictCatalog = [];
let customerDistrictCatalogLoaded = false;
let customerDistrictCatalogPromise = null;
let customerGeoController = null;

function resetGeoOptionsPosition(options){
  if(!options)return;
  options.classList.remove('is-positioned','opens-upward');
  options.style.removeProperty('max-height');
}
function positionCustomerGeoOptions(type){
  const controller=customerGeoController;
  const {search,options}=controller?.elements(type)||{};
  const dialog=document.getElementById('customerDialog');
  if(!search||!options||!dialog)return;
  if(window.matchMedia('(max-width: 767px)').matches){resetGeoOptionsPosition(options);return}
  const inputRect=search.getBoundingClientRect();
  const dialogRect=dialog.getBoundingClientRect();
  const viewportHeight=window.innerHeight||document.documentElement.clientHeight;
  const safeTop=Math.max(12,dialogRect.top+16);
  const safeBottom=Math.min(viewportHeight-12,dialogRect.bottom-16);
  const gap=8,minUsefulHeight=160,preferredHeight=280;
  const below=Math.max(0,safeBottom-inputRect.bottom-gap);
  const above=Math.max(0,inputRect.top-safeTop-gap);
  const opensUpward=below<minUsefulHeight&&above>below;
  const available=opensUpward?above:below;
  const maxHeight=Math.max(132,Math.min(preferredHeight,available||preferredHeight));
  options.classList.add('is-positioned');
  options.classList.toggle('opens-upward',opensUpward);
  options.style.maxHeight=`${Math.round(maxHeight)}px`;
}
function ensureCustomerGeoController(){
  if(customerGeoController)return customerGeoController;
  if(!window.KYUMGeography)throw new Error(customerT('geography.error.componentMissing','مكوّن العنوان الجغرافي غير محمّل.'));
  customerGeoController=window.KYUMGeography.createController({
    ids:{
      region:{wrapper:'customerRegionCombobox',hidden:'customerRegion',search:'customerRegionSearch',options:'customerRegionOptions'},
      city:{wrapper:'customerCityCombobox',hidden:'customerCity',search:'customerCitySearch',options:'customerCityOptions'},
      district:{wrapper:'customerDistrictCombobox',hidden:'customerDistrict',search:'customerDistrictSearch',options:'customerDistrictOptions'}
    },
    optionLimit:250,
    boundAttribute:'customerGeoUnifiedBound',
    onOpen:type=>requestAnimationFrame(()=>positionCustomerGeoOptions(type)),
    onClose:(_type,{options})=>resetGeoOptionsPosition(options)
  }).bind();
  const customerDialog=document.getElementById('customerDialog');
  if(customerDialog&&!customerDialog.dataset.geoUnifiedScrollBound){
    customerDialog.dataset.geoUnifiedScrollBound='1';
    const closeAll=()=>['region','city','district'].forEach(type=>customerGeoController?.close(type));
    customerDialog.addEventListener('scroll',closeAll,{passive:true});
    customerDialog.querySelector('form')?.addEventListener('scroll',closeAll,{passive:true});
    customerDialog.addEventListener('close',closeAll);
    window.addEventListener('resize',closeAll,{passive:true});
  }
  return customerGeoController;
}
function renderCustomerGeography(current={}){return ensureCustomerGeoController().setValue(current)}
function renderCustomerDistrictOptions(currentValue=''){return renderCustomerGeography({district:currentValue})}
function bindCustomerGeographyCascade(){return ensureCustomerGeoController()}
function normalizeCustomerNeighborhoodSearch(value="") {
  return String(value || "")
    .trim()
    .toLowerCase()
    .normalize("NFKD")
    .replace(/[\u064B-\u065F\u0670]/g, "")
    .replace(/[أإآ]/g, "ا")
    .replace(/ة/g, "ه")
    .replace(/ى/g, "ي")
    .replace(/\s+/g, " ");
}
function customerNeighborhoodElements(){
  return {
    wrapper:document.getElementById("customerNeighborhoodCombobox"),
    hidden:document.getElementById("customerNeighborhoodId"),
    search:document.getElementById("customerAddress"),
    toggle:document.getElementById("customerNeighborhoodToggle"),
    options:document.getElementById("customerNeighborhoodOptions")
  };
}
function closeCustomerNeighborhoodOptions(){
  const {wrapper,search,options}=customerNeighborhoodElements();
  if(!wrapper||!search||!options)return;
  wrapper.dataset.open="false";
  search.setAttribute("aria-expanded","false");
  options.classList.add("hidden");
}
function renderCustomerNeighborhoodOptions(query=""){
  const {hidden,options}=customerNeighborhoodElements();
  if(!options)return;
  const q=normalizeCustomerNeighborhoodSearch(query);
  const matches=(customerDistrictCatalog||[])
    .filter(row=>row?.is_active!==false)
    .filter(row=>{const label=customerNeighborhoodLabel(row?.id,row?.name);return !q||normalizeCustomerNeighborhoodSearch(`${row?.name||""} ${label}`).includes(q)})
    .slice(0,250);
  options.replaceChildren();
  if(!matches.length){
    const empty=document.createElement("div");
    empty.className="geo-searchable-empty";
    empty.textContent=customerT("geography.search.noResults","لا توجد نتائج مطابقة.");
    options.appendChild(empty);
    return;
  }
  matches.forEach(row=>{
    const button=document.createElement("button");
    button.type="button";
    button.className=`geo-searchable-option${String(hidden?.value||"")===String(row.id)?" is-selected":""}`;
    button.setAttribute("role","option");
    button.setAttribute("aria-selected",String(String(hidden?.value||"")===String(row.id)));
    button.dataset.customerNeighborhoodId=String(row.id);
    button.textContent=customerNeighborhoodLabel(row.id,row.name);
    options.appendChild(button);
  });
}
function openCustomerNeighborhoodOptions(){
  const {wrapper,search,options}=customerNeighborhoodElements();
  if(!wrapper||!search||!options||search.disabled)return;
  renderCustomerNeighborhoodOptions(search.value);
  wrapper.dataset.open="true";
  search.setAttribute("aria-expanded","true");
  options.classList.remove("hidden");
}
function setCustomerNeighborhood(neighborhoodId="", fallbackAddress=""){
  const {hidden,search}=customerNeighborhoodElements();
  if(!hidden||!search)return null;
  const row=(customerDistrictCatalog||[]).find(item=>String(item.id)===String(neighborhoodId))
    ||(!neighborhoodId&&fallbackAddress?(customerDistrictCatalog||[]).find(item=>normalizeCustomerNeighborhoodSearch(item.name)===normalizeCustomerNeighborhoodSearch(fallbackAddress)):null);
  hidden.value=row?String(row.id):"";
  search.value=row?customerNeighborhoodLabel(row.id,row.name):String(fallbackAddress||"");
  search.dataset.selectedId=row?String(row.id):"";
  search.setCustomValidity("");
  return row||null;
}
function bindCustomerNeighborhoodSearch(){
  const {wrapper,hidden,search,toggle,options}=customerNeighborhoodElements();
  if(!wrapper||!hidden||!search||!options||wrapper.dataset.customerNeighborhoodBound)return;
  wrapper.dataset.customerNeighborhoodBound="1";
  search.addEventListener("focus",openCustomerNeighborhoodOptions);
  search.addEventListener("input",()=>{
    hidden.value="";
    search.dataset.selectedId="";
    search.setCustomValidity("");
    openCustomerNeighborhoodOptions();
  });
  toggle?.addEventListener("click",()=>{
    if(options.classList.contains("hidden"))openCustomerNeighborhoodOptions();else closeCustomerNeighborhoodOptions();
  });
  options.addEventListener("click",event=>{
    const button=event.target.closest("[data-customer-neighborhood-id]");
    if(!button)return;
    setCustomerNeighborhood(button.dataset.customerNeighborhoodId||"");
    closeCustomerNeighborhoodOptions();
    search.focus();
  });
  document.addEventListener("pointerdown",event=>{if(!wrapper.contains(event.target))closeCustomerNeighborhoodOptions();});
}

async function loadCustomerDistrictCatalog(force=false){
  if(!force&&customerDistrictCatalogLoaded)return customerDistrictCatalog;
  if(customerDistrictCatalogPromise)return customerDistrictCatalogPromise;
  if(!window.customerSupabase){bindCustomerGeographyCascade();bindCustomerNeighborhoodSearch();return customerDistrictCatalog}
  customerDistrictCatalogPromise=(async()=>{
    const geo=await window.KYUMGeography.loadCatalog(force);
    customerRegionCatalog=geo.regions;
    customerCityCatalog=geo.cities;
    customerDistrictCatalog=geo.districts;
    customerDistrictCatalogLoaded=true;
    bindCustomerGeographyCascade();
    console.info('[KYUM Geography] unified catalog loaded',{regions:geo.regions.length,cities:geo.cities.length,districts:geo.districts.length});
    return customerDistrictCatalog;
  })();
  try{return await customerDistrictCatalogPromise}catch(error){throw new Error(customerT("geography.error.catalogLoad","تعذر تحميل بيانات المناطق والمدن والأحياء كاملة: {message}",{message:error?.message||"—"}))}finally{customerDistrictCatalogPromise=null}
}

function operationalDefaultRepresentativeId(preferredId = "") {
  const profile = window.CustomerAuth?.getState?.().profile || {};
  const allowedIds = new Set(representatives.map(rep => String(rep.uuid || "")).filter(Boolean));
  const candidates = [preferredId, profile.representative_id, representatives[0]?.uuid]
    .map(value => String(value || ""))
    .filter(Boolean);
  return candidates.find(value => allowedIds.has(value)) || "";
}

async function ensureOperationalReferenceData() {
  try {
    await loadReferenceDataFromSupabase(false);
    refreshReferenceOptions();
    return true;
  } catch (error) {
    console.error("Operational reference data unavailable:", error);
    alert(error instanceof Error
      ? error.message
      : customerT("referenceData.error.requiredLists","تعذر تحميل القوائم المرجعية المطلوبة. أعد المحاولة بعد تحديث الصفحة."));
    return false;
  }
}

async function loadReferenceDataFromSupabase(force = false) {
  if (!window.ReferenceDataService) return;

  const cacheIsFresh =
    referenceDataLoaded &&
    (Date.now() - referenceDataLoadedAt) < REFERENCE_DATA_TTL_MS;

  if (!force && cacheIsFresh) return;
  if (referenceDataLoadPromise) return referenceDataLoadPromise;

  if (force) {
    window.ReferenceDataService.invalidate?.();
  }

  referenceDataLoading = true;
  showDataStatus("referenceDataStatus", customerT("referenceData.loading","جاري تحميل البيانات المرجعية..."), "info");
  showDataStatus("representativesStatus", customerT("representatives.loading","جاري تحميل المندوبين..."), "info");

  referenceDataLoadPromise = (async () => {
    try {
      const results = await Promise.allSettled([
        window.ReferenceDataService.listRepresentatives(true),
        window.ReferenceDataService.listInterests(true),
        window.ReferenceDataService.listReasons(true)
      ]);

      const [representativesResult, interestsResult, reasonsResult] = results;
      const failures = [];

      if (representativesResult.status === "fulfilled") {
        representativeRecords = representativesResult.value || [];
      } else {
        failures.push(customerT("referenceData.item.representatives","المندوبين"));
        console.error("Representatives reference load failed:", representativesResult.reason);
      }

      if (interestsResult.status === "fulfilled") {
        interestRecords = interestsResult.value || [];
      } else {
        failures.push(customerT("referenceData.item.interests","مجالات الاهتمام"));
        console.error("Interest categories load failed:", interestsResult.reason);
      }

      if (reasonsResult.status === "fulfilled") {
        reasonRecords = reasonsResult.value || [];
      } else {
        failures.push(customerT("referenceData.item.reasons","أسباب عدم البيع"));
        console.error("No-sale reasons load failed:", reasonsResult.reason);
      }

      referenceDataLoaded = results.some(result => result.status === "fulfilled");
      referenceDataLoadedAt = Date.now();
      refreshReferenceOptions();

      const failureMessage = failures.length
        ? customerT("referenceData.error.partialLoad","تعذر تحميل: {items}. تحقق من صلاحيات البيانات المرجعية.",{items:failures.join(customerT("shared.separator.comma","، "))})
        : "";
      showDataStatus("referenceDataStatus", failureMessage, failures.length ? "error" : "info");
      showDataStatus("representativesStatus", representativesResult.status === "rejected"
        ? customerT("representatives.error.allowedList","تعذر تحميل قائمة المندوبين المسموحين.")
        : "", representativesResult.status === "rejected" ? "error" : "info");

      if (failures.length === results.length) {
        throw new Error(failureMessage || customerT("referenceData.error.load","تعذر تحميل البيانات المرجعية."));
      }
    } catch (error) {
      console.error("Reference data load failed:", error);
      const message = error instanceof Error ? window.PetatoeLocalization?.translateMessage?.(error.message) || error.message : customerT("shared.error.loadData","تعذر تحميل البيانات.");
      showDataStatus("referenceDataStatus", message, "error");
      showDataStatus("representativesStatus", message, "error");
      throw error;
    } finally {
      referenceDataLoading = false;
      referenceDataLoadPromise = null;
    }
  })();

  return referenceDataLoadPromise;
}

function setOptions() {
  refreshReferenceOptions();
}

let activeViewKey = null;

function routeFromLocation() {
  const raw = String(window.location.hash || "").replace(/^#\/?/, "").trim();
  return raw || null;
}

function currentAppHistoryDepth() {
  const depth = Number(window.history.state?.kyumDepth);
  return Number.isInteger(depth) && depth >= 0 ? depth : 0;
}

function updateHeaderBackButton() {
  const button = document.getElementById("headerBackButton");
  if (!button) return;
  button.disabled = currentAppHistoryDepth() <= 0;
}

function syncRouteLocation(viewKey, replace = false) {
  if (!viewKey) return;
  const nextHash = `#/${encodeURIComponent(viewKey)}`;
  if (window.location.hash === nextHash) {
    updateHeaderBackButton();
    return;
  }
  const method = replace ? "replaceState" : "pushState";
  const currentDepth = currentAppHistoryDepth();
  const nextDepth = replace ? currentDepth : currentDepth + 1;
  window.history[method]({ kyumView: viewKey, kyumDepth: nextDepth }, "", nextHash);
  updateHeaderBackButton();
}

function switchView(requestedName, options = {}) {
  const requestedView = String(requestedName || "").trim();
  const permissions = window.PermissionEngine || window.CustomerPermissions;
  const authState = window.CustomerAuth?.getState?.();

  if (!views[requestedView]) {
    console.warn(`Unknown view blocked: ${requestedView}`);
    window.dispatchEvent(new CustomEvent("kyum-navigation-blocked", {
      detail: { requestedView, reason: "unknown_view" }
    }));
    return false;
  }

  if (authState?.profile) {
    const authorization = permissions?.authorize?.(requestedView, "dashboard")
      || permissions?.authorizeView?.(requestedView, "dashboard")
      || {
        allowed: permissions?.canView?.(requestedView) === true || permissions?.canScreen?.(requestedView, "view") === true,
        target: permissions?.firstAllowedScreen?.("dashboard") || null,
        reason: "permission_denied"
      };

    const visibleTrustedDailyNavigation = requestedView === "dailyOperations"
      && options.trustedNavigation === true
      && !document.querySelector('.nav-item[data-view="dailyOperations"]')?.classList.contains("hidden")
      && document.querySelector('.nav-item[data-view="dailyOperations"]')?.disabled !== true;

    if (!authorization.allowed && !visibleTrustedDailyNavigation) {
      console.warn(`Unauthorized view blocked: ${requestedView}`);
      window.dispatchEvent(new CustomEvent("kyum-navigation-blocked", {
        detail: { requestedView, reason: authorization.reason, fallback: authorization.target }
      }));
      if (authorization.target && authorization.target !== requestedView) {
        return switchView(authorization.target, {
          silent: true,
          permissionFallback: true,
          replaceHistory: true
        });
      }
      return false;
    }
  }

  const name = requestedView;
  const viewRenderStartedAt = performance.now();
  if (name !== "systemHealth") stopSystemHealthAutoRefresh();
  Object.entries(views).forEach(([key, element]) => {
    const isActive = key === name;
    element.classList.toggle("hidden", !isActive);
    element.setAttribute("aria-hidden", String(!isActive));
    if ("inert" in element) element.inert = !isActive;
  });
  document.querySelectorAll(".nav-item").forEach(btn => btn.classList.toggle("active", btn.dataset.view === name));


  if (name === "aboutApp") {
    initializeAboutAppCenter();
    renderAboutAppCenter();
  }

  if (name === "dailyOperations") {
    loadDailyOperations(false);
  }
  if (name === "users") {
    populateSecurityOptions();
    loadUsersFromSupabase();
    renderUsers();
  }
  if (name === "permissions") {
    populateSecurityOptions();
    loadPermissionsMatrix();
  }
  if (name === "activityLog") {
    loadActivity();
  }

  if (name === "backups") {
    loadBackupHistory();
  }
  if (name === "systemHealth") {
    loadSystemHealth(true, { refreshRetention: true });
    startSystemHealthAutoRefresh();
  }
  if (name === "reportsOverview") {
    ensureReportsData().then(renderReportsOverview);
  }
  if (name === "advancedAnalytics") window.AdvancedAnalyticsUI?.activate?.();
  if (name === "servicesReports") window.ServicesReportsUI?.activate?.();
  if (name === "carsTeamsReports") {
    window.CarsTeamsReportsUI?.activate?.();
  }
  if (name === "salesReports") {
    window.SalesReportsUI?.activate?.(false);
  }
  if (name === "dailyPerformanceReport") {
    loadDailyPerformanceReport(true);
  }
  if (name === "notificationCenter") {
    window.NotificationCenterUI?.loadConfig?.(true);
  }
  if (name === "translationCenter") {
    window.TranslationCenterUI?.load?.(false);
  }
  if (name === "systemSettings") {
    loadSystemSettings();
  }

  if (["payrollManagement","salaryStatement","commissionManagement","commissionStatement","payrollReference"].includes(name)) {
    window.PayrollUI?.activate?.(name);
  }

  if (SEA_VIBE_PAYROLL_VIEWS.includes(name)) {
    window.SeaVibePayrollUI?.activate?.(name);
  }

  if (name.startsWith("seaVibe") && !SEA_VIBE_PAYROLL_VIEWS.includes(name)) {
    window.SeaVibeUI?.activate?.(name);
  }

  window.DaftraFoundationUI?.onViewChanged?.(name);
  window.DaftraInvoiceWorkspace?.onViewChanged?.(name);
  renderActivePageMeta(name);
  requestAnimationFrame(() => {
    window.PerformanceMonitor?.recordRender(
      name,
      performance.now() - viewRenderStartedAt
    );
  });

  if (name === "dashboard") {
    renderDashboard();
    ensureDashboardRepresentativeSettings().then(() => renderDashboard());
  }
  if (name === "customers") {
    loadCustomersFromSupabase();
    renderCustomers();
  }
  if (name === "followups") {
    loadFollowupsFromSupabase();
    renderFollowups();
  }
  if (name === "quotations") {
    loadQuotationsFromSupabase();
    renderQuotations();
  }
  if (name === "representatives") {
    loadReferenceDataFromSupabase();
    renderRepresentatives();
  }
  if (name === "settings") {
    loadReferenceDataFromSupabase();
    loadCustomersFromSupabase();
    renderReferenceData();
    renderReferenceCustomers();
  }

  activeViewKey = name;
  if (!options.fromHistory) {
    syncRouteLocation(name, Boolean(options.replaceHistory || options.permissionFallback));
  }
  updateHeaderBackButton();
  window.dispatchEvent(new CustomEvent("kyum-view-changed", { detail: { view: name } }));
  return true;
}


window.addEventListener("petatoe-language-changed", () => {
  window.PetatoeLocalization?.applyStatic?.(document);
  const current = activeViewKey;
  renderActivePageMeta();
  refreshReferenceLocalizationLabels();
  if (current === "followups") { renderFollowups(); showDataStatus("followupsStatus", formatOfflineCacheStatus(window.FollowupsService?.getLastReadStatus?.()), "info"); }
  if (current === "users") { populateSecurityOptions(); renderUsers(); }
  if (current === "permissions") { populateSecurityOptions(); renderPermissionsMatrix(document.getElementById("permissionsRoleSelect")?.value || "sales_manager"); }
  if (current === "activityLog") renderActivity();
  if (current === "backups") renderBackupHistory();
  if (current === "systemHealth" && systemHealthSnapshot) renderSystemHealth();
  if (current === "systemHealth" && latestDiagnosticsReport) renderDiagnosticsReport(latestDiagnosticsReport);
  if (current === "aboutApp") renderAboutAppCenter();
  if (current === "representatives") renderRepresentatives();
  if (current === "settings") { renderReferenceData(); renderReferenceCustomers(); }
  if (current === "reportsOverview" && currentReportsSnapshot) { populateReportsRepresentativeFilter(); renderReportsOverview(); }
  if (current === "advancedAnalytics") window.AdvancedAnalyticsUI?.render?.();
  if (current === "servicesReports") window.ServicesReportsUI?.render?.();
  if (current === "salesReports") window.SalesReportsUI?.render?.();
  if (current === "carsTeamsReports") window.CarsTeamsReportsUI?.render?.();
  const customer360Dialog = document.getElementById("customerDetailsDialog");
  if (customer360Dialog?.open && customer360Dialog.dataset.customerId) showCustomerDetails(customer360Dialog.dataset.customerId);
  if (document.getElementById("customerImportDialog")?.open && customerImportPreview) renderCustomerImportPreview(customerImportPreview);
  if (document.getElementById("representativeImportDialog")?.open && representativeImportPreview) renderRepresentativeImportPreview(representativeImportPreview);
});
window.addEventListener("petatoe-localization-updated", () => {
  window.PetatoeLocalization?.applyStatic?.(document);
  renderActivePageMeta();
  refreshReferenceLocalizationLabels();
  if (customersLoaded) {
    renderCustomers();
    if (activeViewKey === "customers") showDataStatus("customersStatus", formatOfflineCacheStatus(window.CustomersService?.getLastReadStatus?.()), "info");
    if (activeViewKey === "settings") renderReferenceCustomers();
    if (activeViewKey === "dashboard") renderDashboard();
    const customer360Dialog = document.getElementById("customerDetailsDialog");
    if (customer360Dialog?.open && customer360Dialog.dataset.customerId) {
      showCustomerDetails(customer360Dialog.dataset.customerId);
    }
  }
  if (followupsLoaded) {
    renderFollowups();
    if (activeViewKey === "followups") showDataStatus("followupsStatus", formatOfflineCacheStatus(window.FollowupsService?.getLastReadStatus?.()), "info");
  }
  if (quotationsLoaded) {
    renderQuotations();
    if (activeViewKey === "quotations") showDataStatus("quotationsStatus", formatOfflineCacheStatus(window.QuotationsService?.getLastReadStatus?.()), "info");
  }
});

window.addEventListener("kyum-geography-cache-updated", event => {
  const geo = event?.detail?.catalog || window.KYUMGeography?.getCatalog?.();
  if (!geo) return;
  customerRegionCatalog = Array.isArray(geo.regions) ? geo.regions : customerRegionCatalog;
  customerCityCatalog = Array.isArray(geo.cities) ? geo.cities : customerCityCatalog;
  customerDistrictCatalog = Array.isArray(geo.districts) ? geo.districts : customerDistrictCatalog;
  customerDistrictCatalogLoaded = Boolean(customerDistrictCatalog?.length);
  if (customersLoaded) {
    renderCustomers();
    if (activeViewKey === "settings") renderReferenceCustomers();
    if (activeViewKey === "dashboard") renderDashboard();
    if (activeViewKey === "salesReports") window.SalesReportsUI?.render?.();
    const customer360Dialog = document.getElementById("customerDetailsDialog");
    if (customer360Dialog?.open && customer360Dialog.dataset.customerId) {
      showCustomerDetails(customer360Dialog.dataset.customerId);
    }
  }
});

window.KYUMNavigation = Object.freeze({
  open: (viewKey, options = {}) => switchView(viewKey, options),
  current: () => activeViewKey,
  canOpen: viewKey => Boolean(views[viewKey]) && Boolean(
    window.PermissionEngine?.canView?.(viewKey)
      ?? window.CustomerPermissions?.canScreen?.(viewKey, "view")
  )
});


function dashboardRepresentativeSettingMap() {
  const map = new Map();
  employeeReportSettings.forEach(item => {
    const representativeId = String(item?.representativeId || "").trim();
    if (!representativeId) return;
    const current = map.get(representativeId);
    const visible = item.includeInDashboardPerformance !== false;
    map.set(representativeId, current === undefined ? visible : (current || visible));
  });
  return map;
}

function dashboardVisibleRepresentatives() {
  if (!employeeReportSettings.length) return representatives;
  const settingMap = dashboardRepresentativeSettingMap();
  return representatives.filter(rep => !settingMap.has(String(rep.uuid || "")) || settingMap.get(String(rep.uuid || "")) !== false);
}

function dashboardHiddenRepresentativeNames() {
  const visibleNames = new Set(dashboardVisibleRepresentatives().map(rep => rep.name));
  return new Set(representatives.filter(rep => !visibleNames.has(rep.name)).map(rep => rep.name));
}

function refreshDashboardRepresentativeOptions() {
  const select = document.getElementById("dashboardRepFilter");
  if (!select) return;
  const current = select.value || "";
  const visibleRepresentatives = dashboardVisibleRepresentatives();
  replaceSelectOptions(
    select,
    visibleRepresentatives.map(rep => ({ label: rep.name, value: rep.name })),
    customerT("dashboard.filter.allReps", "كل المندوبين"),
    visibleRepresentatives.some(rep => rep.name === current) ? current : ""
  );
}

async function ensureDashboardRepresentativeSettings(force = false) {
  if (!window.EmployeeReportSettingsService?.listForDate) return;
  if (employeeReportSettings.length && !force) return;
  try {
    employeeReportSettings = await window.EmployeeReportSettingsService.listForDate(undefined, { force });
    refreshDashboardRepresentativeOptions();
  } catch (error) {
    console.warn("[Dashboard] Employee visibility settings unavailable; using default representatives.", error);
  }
}

function dashboardFilterState() {
  return {
    representative: document.getElementById("dashboardRepFilter")?.value || "",
    from: document.getElementById("dashboardDateFrom")?.value || "",
    to: document.getElementById("dashboardDateTo")?.value || ""
  };
}

function dashboardDateLocale() {
  return window.PetatoeLocalization?.effectiveLanguage?.() === "en" ? "en-US-u-ca-gregory-nu-latn" : "ar-SA-u-ca-gregory-nu-latn";
}

function dashboardIsoToDate(value) {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(value || ""));
  if (!match) return null;
  const date = new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]));
  return Number.isNaN(date.getTime()) ? null : date;
}

function dashboardDateToIso(date) {
  if (!(date instanceof Date) || Number.isNaN(date.getTime())) return "";
  const y = String(date.getFullYear()).padStart(4, "0");
  const m = String(date.getMonth() + 1).padStart(2, "0");
  const d = String(date.getDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

function dashboardFormatPickedDate(value) {
  const date = dashboardIsoToDate(value);
  if (!date) return "";
  return new Intl.DateTimeFormat(dashboardDateLocale(), { year: "numeric", month: "short", day: "2-digit" }).format(date);
}

const dashboardCalendarState = { targetId: "", month: null, popover: null };

function syncDashboardDatePlaceholderState() {
  [["dashboardDateFrom", "dashboard.filter.fromDisplay"], ["dashboardDateTo", "dashboard.filter.toDisplay"]].forEach(([id, key]) => {
    const input = document.getElementById(id);
    const wrapper = input?.closest?.(".dashboard-date-filter");
    const display = wrapper?.querySelector?.(".dashboard-date-display-text");
    if (!input || !wrapper) return;
    wrapper.classList.toggle("has-value", Boolean(input.value));
    if (display) display.textContent = input.value ? dashboardFormatPickedDate(input.value) : customerT(key, id === "dashboardDateFrom" ? "من تاريخ" : "إلى تاريخ");
  });
  if (dashboardCalendarState.popover && !dashboardCalendarState.popover.hidden) drawDashboardCalendar();
}

function ensureDashboardCalendar() {
  if (dashboardCalendarState.popover) return dashboardCalendarState.popover;
  const popover = document.createElement("div");
  popover.className = "dashboard-date-popover";
  popover.hidden = true;
  popover.setAttribute("role", "dialog");
  popover.setAttribute("aria-modal", "false");
  document.body.appendChild(popover);
  dashboardCalendarState.popover = popover;
  return popover;
}

function positionDashboardCalendar() {
  const popover = dashboardCalendarState.popover;
  const trigger = document.querySelector(`[data-dashboard-date-target="${CSS.escape(dashboardCalendarState.targetId)}"]`);
  if (!popover || !trigger || popover.hidden) return;
  const rect = trigger.getBoundingClientRect();
  const width = Math.min(340, window.innerWidth - 24);
  const left = Math.max(12, Math.min(window.innerWidth - width - 12, rect.left));
  const desiredTop = rect.bottom + 8;
  const estimatedHeight = Math.min(430, window.innerHeight - 24);
  const top = desiredTop + estimatedHeight > window.innerHeight ? Math.max(12, rect.top - Math.min(380, rect.top - 12) - 8) : desiredTop;
  popover.style.width = `${width}px`;
  popover.style.left = `${left}px`;
  popover.style.top = `${top}px`;
}

function drawDashboardCalendar() {
  const popover = ensureDashboardCalendar();
  if (!dashboardCalendarState.targetId) return;
  const input = document.getElementById(dashboardCalendarState.targetId);
  const selected = dashboardIsoToDate(input?.value);
  const month = dashboardCalendarState.month || selected || new Date();
  dashboardCalendarState.month = new Date(month.getFullYear(), month.getMonth(), 1);
  const locale = dashboardDateLocale();
  const lang = window.PetatoeLocalization?.effectiveLanguage?.() === "en" ? "en" : "ar";
  popover.dir = lang === "en" ? "ltr" : "rtl";
  popover.lang = lang;
  const monthTitle = new Intl.DateTimeFormat(locale, { month: "long", year: "numeric" }).format(month);
  const firstWeekday = new Date(month.getFullYear(), month.getMonth(), 1).getDay();
  const gridStart = new Date(month.getFullYear(), month.getMonth(), 1 - firstWeekday);
  const weekdayFmt = new Intl.DateTimeFormat(locale, { weekday: "narrow" });
  const weekdayBase = new Date(2026, 7, 16);
  const weekdays = Array.from({length:7}, (_,i)=>weekdayFmt.format(new Date(weekdayBase.getFullYear(),weekdayBase.getMonth(),weekdayBase.getDate()+i)));
  const todayIso = dashboardDateToIso(new Date());
  const selectedIso = input?.value || "";
  const days = Array.from({length:42}, (_,i)=>{
    const date = new Date(gridStart.getFullYear(), gridStart.getMonth(), gridStart.getDate()+i);
    const iso = dashboardDateToIso(date);
    const outside = date.getMonth() !== month.getMonth();
    return `<button type="button" class="dashboard-date-day${outside?' is-outside':''}${iso===selectedIso?' is-selected':''}${iso===todayIso?' is-today':''}" data-dashboard-pick-date="${iso}">${new Intl.NumberFormat('en-US-u-nu-latn',{useGrouping:false}).format(date.getDate())}</button>`;
  }).join("");
  popover.innerHTML = `<div class="dashboard-date-popover-head"><button type="button" class="dashboard-date-nav" data-dashboard-calendar-prev aria-label="${escapeHtml(customerT('dashboard.calendar.previousMonth','الشهر السابق'))}"><svg viewBox="0 0 24 24"><path d="m15 18-6-6 6-6"/></svg></button><div class="dashboard-date-popover-title">${escapeHtml(monthTitle)}</div><button type="button" class="dashboard-date-nav" data-dashboard-calendar-next aria-label="${escapeHtml(customerT('dashboard.calendar.nextMonth','الشهر التالي'))}"><svg viewBox="0 0 24 24"><path d="m9 18 6-6-6-6"/></svg></button></div><div class="dashboard-date-weekdays">${weekdays.map(day=>`<span>${escapeHtml(day)}</span>`).join('')}</div><div class="dashboard-date-days">${days}</div><div class="dashboard-date-popover-actions"><button type="button" data-dashboard-calendar-today>${escapeHtml(customerT('dashboard.calendar.today','اليوم'))}</button><button type="button" data-dashboard-calendar-clear>${escapeHtml(customerT('dashboard.calendar.clear','مسح'))}</button></div>`;
  positionDashboardCalendar();
}

function openDashboardCalendar(targetId, trigger) {
  const popover = ensureDashboardCalendar();
  dashboardCalendarState.targetId = targetId;
  const current = dashboardIsoToDate(document.getElementById(targetId)?.value);
  dashboardCalendarState.month = current ? new Date(current.getFullYear(), current.getMonth(), 1) : new Date(new Date().getFullYear(), new Date().getMonth(), 1);
  popover.hidden = false;
  drawDashboardCalendar();
}

function closeDashboardCalendar() {
  if (dashboardCalendarState.popover) dashboardCalendarState.popover.hidden = true;
  dashboardCalendarState.targetId = "";
}

function setDashboardCalendarValue(value) {
  const input = document.getElementById(dashboardCalendarState.targetId);
  if (!input) return;
  input.value = value || "";
  input.dispatchEvent(new Event("change", { bubbles: true }));
  closeDashboardCalendar();
}

function initializeDashboardCalendar() {
  document.querySelectorAll("[data-dashboard-date-target]").forEach(button => {
    if (button.dataset.dashboardCalendarBound === "true") return;
    button.dataset.dashboardCalendarBound = "true";
    button.addEventListener("click", () => openDashboardCalendar(button.dataset.dashboardDateTarget, button));
  });
  document.addEventListener("click", event => {
    const popover = dashboardCalendarState.popover;
    if (!popover || popover.hidden) return;
    if (event.target.closest?.("[data-dashboard-date-target]")) return;
    const prev = event.target.closest?.("[data-dashboard-calendar-prev]");
    const next = event.target.closest?.("[data-dashboard-calendar-next]");
    const day = event.target.closest?.("[data-dashboard-pick-date]");
    if (prev || next) {
      const delta = prev ? -1 : 1;
      dashboardCalendarState.month = new Date(dashboardCalendarState.month.getFullYear(), dashboardCalendarState.month.getMonth()+delta, 1);
      drawDashboardCalendar();
      return;
    }
    if (day) { setDashboardCalendarValue(day.dataset.dashboardPickDate); return; }
    if (event.target.closest?.("[data-dashboard-calendar-today]")) { setDashboardCalendarValue(dashboardDateToIso(new Date())); return; }
    if (event.target.closest?.("[data-dashboard-calendar-clear]")) { setDashboardCalendarValue(""); return; }
    if (!event.target.closest?.(".dashboard-date-popover")) closeDashboardCalendar();
  });
  window.addEventListener("resize", positionDashboardCalendar, { passive: true });
  window.addEventListener("scroll", positionDashboardCalendar, { passive: true, capture: true });
}

function dateInRange(value, from, to) {
  if (!value) return !from && !to;
  return (!from || value >= from) && (!to || value <= to);
}

function dashboardData() {
  const filters=dashboardFilterState();
  const filteredCustomers=[...customers];
  const filteredFollowups=followups.filter(item=>(!filters.representative||item.representative===filters.representative)&&dateInRange(item.contactDate,filters.from,filters.to));
  const filteredQuotations=quotations.filter(item=>(!filters.representative||item.representative===filters.representative)&&dateInRange(item.quotationDate,filters.from,filters.to));
  return {filters,customers:filteredCustomers,followups:filteredFollowups,quotations:filteredQuotations};
}

function renderDashboard() {
  const settingsButton=document.getElementById("dashboardRepresentativeVisibilityBtn"); settingsButton?.classList.toggle("hidden",!window.EmployeeReportSettingsService?.canManage?.());
  const data=dashboardData(),filteredCustomers=data.customers,filteredFollowups=data.followups,filteredQuotations=data.quotations;
  const dueToday=filteredFollowups.filter(item=>followupStatus(item)==="today").length,overdue=filteredFollowups.filter(item=>followupStatus(item)==="overdue").length,accepted=filteredQuotations.filter(item=>item.status==="مقبول"),rejected=filteredQuotations.filter(item=>item.status==="مرفوض");
  const totalQuotationValue=filteredQuotations.reduce((s,i)=>s+Number(i.amount||0),0),acceptedValue=accepted.reduce((s,i)=>s+Number(i.amount||0),0),conversionRate=filteredQuotations.length?(accepted.length/filteredQuotations.length)*100:0;
  const stats=[[customerT("dashboard.stats.customers","إجمالي العملاء"),filteredCustomers.length],[customerT("dashboard.stats.followups","إجمالي المتابعات"),filteredFollowups.length],[customerT("dashboard.stats.today","متابعات اليوم"),dueToday],[customerT("dashboard.stats.overdue","متابعات متأخرة"),overdue],[customerT("dashboard.stats.contracts","عدد عقود العملاء"),filteredQuotations.length],[customerT("dashboard.stats.contractValue","قيمة العقود"),formatCurrency(totalQuotationValue)],[customerT("dashboard.stats.accepted","العقود المقبولة"),accepted.length],[customerT("dashboard.stats.acceptedValue","قيمة المقبول"),formatCurrency(acceptedValue)],[customerT("dashboard.stats.rejected","العقود المرفوضة"),rejected.length],[customerT("dashboard.stats.conversion","نسبة التحويل"),`${conversionRate.toFixed(1)}%`]];
  const dashboardKpiIcons=[
    '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8M22 21v-2a4 4 0 0 0-3-3.87"/></svg>',
    '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 2v4M16 2v4M3 9h18M5 4h14a2 2 0 0 1 2 2v14H3V6a2 2 0 0 1 2-2Z"/></svg>',
    '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="m5 12 4 4L19 6M4 21h16"/></svg>',
    '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 8v5l3 2M21 12a9 9 0 1 1-9-9 9 9 0 0 1 9 9Z"/></svg>',
    '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 3h12v18H6zM9 7h6M9 11h6M9 15h4"/></svg>',
    '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 7h16M6 4h12l2 16H4L6 4Zm3 7h6"/></svg>'
  ];
  document.getElementById("statsGrid").innerHTML=stats.map(([l,v],index)=>`<article class="stat-card"><span class="petatoe-kpi-icon">${dashboardKpiIcons[index%dashboardKpiIcons.length]}</span><span>${l}</span><strong>${v}</strong></article>`).join("");
  const periodText=data.filters.from||data.filters.to?customerT("dashboard.period.range","الفترة: {from} — {to}",{from:data.filters.from?formatDate(data.filters.from):customerT("dashboard.period.start","البداية"),to:data.filters.to?formatDate(data.filters.to):customerT("dashboard.period.today","اليوم")}):customerT("dashboard.period.all","الفترة: جميع البيانات"); document.getElementById("dashboardPeriodLabel").textContent=periodText;
  renderRepresentativePerformance(data); renderQuotationStatusAnalytics(filteredQuotations); renderNoSaleReasonAnalytics([],filteredQuotations); renderActivityTrend(data);
  const latest=[...filteredCustomers].sort((a,b)=>String(b.createdAt||"").localeCompare(String(a.createdAt||""))).slice(0,5);
  document.getElementById("recentCustomers").innerHTML=latest.length?`<div class="simple-list">${latest.map(c=>`<div class="simple-item"><div><strong>${escapeHtml(c.name)}</strong><span>${escapeHtml(c.customerNumber||"—")} · ${escapeHtml(c.phone||"—")}</span></div><span>${escapeHtml(customerNeighborhoodLabel(c.neighborhoodId,c.address)||"—")}</span></div>`).join("")}</div>`:`<div class="empty-state">${customerT("dashboard.recent.empty","لا توجد بيانات عملاء.")}</div>`;
  const attention=filteredFollowups.filter(item=>["today","overdue"].includes(followupStatus(item))).sort((a,b)=>String(a.nextFollowupDate).localeCompare(String(b.nextFollowupDate))).slice(0,6);
  document.getElementById("attentionFollowups").innerHTML=attention.length?`<div class="simple-list">${attention.map(item=>{const c=customerById(item.customerId),status=followupStatus(item);return `<div class="attention-item ${status==="overdue"?"overdue":""}"><div><strong>${escapeHtml(c?.name||customerT("customers.unknown","عميل غير معروف"))}</strong><span>${escapeHtml(item.representative)} · ${escapeHtml(followupResultLabel(item.result))}</span></div><span>${statusLabel(status)} · ${formatDate(item.nextFollowupDate)}</span></div>`;}).join("")}</div>`:`<div class="empty-state">${customerT("dashboard.attention.empty","لا توجد متابعات تحتاج انتباهًا حاليًا.")}</div>`;
}

function renderRepresentativePerformance(data) {
  const rows=dashboardVisibleRepresentatives().map(rep=>{const f=data.followups.filter(x=>x.representative===rep.name),q=data.quotations.filter(x=>x.representative===rep.name),accepted=q.filter(x=>x.status==="مقبول"),conversion=q.length?(accepted.length/q.length)*100:0;return{name:rep.name,followups:f.length,quotations:q.length,quotationValue:q.reduce((s,x)=>s+Number(x.amount||0),0),conversion};}).filter(r=>r.followups||r.quotations);
  document.getElementById("representativePerformance").innerHTML=rows.length?rows.map(r=>`<article class="performance-card"><div class="performance-card-head"><strong>${escapeHtml(r.name)}</strong><span>${customerT("dashboard.reps.conversion","نسبة التحويل {value}%",{value:r.conversion.toFixed(1)})}</span></div><div class="performance-metrics"><div class="performance-metric"><span>${customerT("dashboard.reps.followups","المتابعات")}</span><strong>${r.followups}</strong></div><div class="performance-metric"><span>${customerT("dashboard.reps.contracts","العقود")}</span><strong>${r.quotations}</strong></div><div class="performance-metric"><span>${customerT("dashboard.reps.contractValue","قيمة العقود")}</span><strong>${formatCurrency(r.quotationValue)}</strong></div><div class="performance-metric"><span>${customerT("dashboard.reps.conversionLabel","التحويل")}</span><strong>${r.conversion.toFixed(1)}%</strong></div></div></article>`).join(""):`<div class="empty-state">${customerT("dashboard.reps.empty","لا توجد بيانات أداء ضمن الفلاتر.")}</div>`;
}

function renderBarChart(containerId, rows) {
  const container = document.getElementById(containerId);
  if (!rows.length) {
    container.innerHTML = `<div class="empty-state">${customerT("dashboard.chart.empty","لا توجد بيانات كافية.")}</div>`;
    return;
  }

  const max = Math.max(1, ...rows.map(row => row.value));
  container.innerHTML = rows.map(row => `
    <div class="chart-row">
      <span class="chart-label">${escapeHtml(row.label)}</span>
      <div class="chart-track"><div class="chart-fill" style="width:${(row.value / max) * 100}%"></div></div>
      <span class="chart-value">${row.value}</span>
    </div>`).join("");
}

function renderInterestAnalytics() {}

function renderQuotationStatusAnalytics(filteredQuotations) {
  const statuses = ["قيد التنفيذ", "مقبول", "مرفوض"];
  const rows = statuses.map(status => ({
    label: customerT(status === "قيد التنفيذ" ? "contracts.status.inProgress" : status === "مقبول" ? "contracts.status.accepted" : "contracts.status.rejected", status),
    value: filteredQuotations.filter(q => canonicalQuotationStatus(q.status) === status).length
  })).filter(row => row.value > 0);

  renderBarChart("quotationStatusAnalytics", rows);
}

function renderNoSaleReasonAnalytics(_filteredCustomers, filteredQuotations) {
  const counts=new Map(); filteredQuotations.forEach(q=>{const reason=q.rejectionReason;if(q.status==="مرفوض"&&reason)counts.set(reason,(counts.get(reason)||0)+1);});
  const rows=[...counts.entries()].map(([label,value])=>({label,value})).sort((a,b)=>b.value-a.value); renderBarChart("noSaleReasonAnalytics",rows);
}

function renderActivityTrend(data) {
  const dateMap = new Map();

  function ensureDate(date) {
    if (!date) return null;
    if (!dateMap.has(date)) {
      dateMap.set(date, { customers: 0, followups: 0, quotations: 0 });
    }
    return dateMap.get(date);
  }

  data.customers.forEach(item => {
    const row = ensureDate(item.contactDate);
    if (row) row.customers += 1;
  });
  data.followups.forEach(item => {
    const row = ensureDate(item.contactDate);
    if (row) row.followups += 1;
  });
  data.quotations.forEach(item => {
    const row = ensureDate(item.quotationDate);
    if (row) row.quotations += 1;
  });

  const rows = [...dateMap.entries()]
    .sort(([a], [b]) => a.localeCompare(b))
    .slice(-14);

  const container = document.getElementById("activityTrend");
  if (!rows.length) {
    container.innerHTML = `<div class="empty-state">${customerT("dashboard.activity.empty","لا توجد بيانات زمنية كافية.")}</div>`;
    return;
  }

  const max = Math.max(1, ...rows.flatMap(([, v]) => [v.customers, v.followups, v.quotations]));
  container.innerHTML = `
    <div class="trend-legend">
      <span>${customerT("dashboard.activity.customers","العملاء")}</span>
      <span>${customerT("dashboard.activity.followups","المتابعات")}</span>
      <span>${customerT("dashboard.activity.contracts","العروض")}</span>
    </div>
    <div class="trend-bars">
      ${rows.map(([date, values]) => `
        <div class="trend-day">
          <div class="trend-day-bars">
            <div class="trend-bar" title="${escapeHtml(customerT("dashboard.activity.customersTitle","العملاء: {count}",{count:values.customers}))}" style="height:${Math.max(2, (values.customers / max) * 160)}px"></div>
            <div class="trend-bar followups" title="${escapeHtml(customerT("dashboard.activity.followupsTitle","المتابعات: {count}",{count:values.followups}))}" style="height:${Math.max(2, (values.followups / max) * 160)}px"></div>
            <div class="trend-bar quotations" title="${escapeHtml(customerT("dashboard.activity.contractsTitle","العروض: {count}",{count:values.quotations}))}" style="height:${Math.max(2, (values.quotations / max) * 160)}px"></div>
          </div>
          <span class="trend-day-label">${formatDate(date)}</span>
        </div>`).join("")}
    </div>`;
}

function canScreenAction(screenKey, action = "view") {
  if (window.PermissionEngine?.can) return window.PermissionEngine.can(screenKey, action);
  return Boolean(window.CustomerPermissions?.canScreen?.(screenKey, action));
}

function requireScreenAction(screenKey, action, message) {
  if (window.PermissionEngine?.requireAction) {
    return window.PermissionEngine.requireAction(screenKey, action, { message });
  }
  return Boolean(window.CustomerPermissions?.requireAction?.(screenKey, action, { message }));
}

function roleLabel(role) {
  return window.CustomerPermissions?.roleLabels?.[role] || role;
}

function l1T(key, vars = {}) {
  return window.PetatoeLocalization?.t?.(key, vars) || key;
}

function l1Locale() {
  return window.PetatoeLocalization?.effectiveLanguage?.() === "en"
    ? "en-US-u-ca-gregory-nu-latn"
    : "ar-SA-u-ca-gregory-nu-latn";
}

function l1DateTime(value, options = undefined) {
  const date = value instanceof Date ? value : new Date(value);
  return Number.isNaN(date.getTime()) ? "—" : date.toLocaleString(l1Locale(), options);
}

function l1ScreenName(screenKey) {
  const nav = document.querySelector(`.nav-item[data-view="${CSS.escape(String(screenKey || ""))}"] [data-petatoe-i18n]`);
  if (nav?.dataset?.petatoeI18n) return l1T(nav.dataset.petatoeI18n);
  const value = pageMeta[screenKey]?.[0];
  return value && value.includes(".") ? l1T(value) : (value || String(screenKey || ""));
}

function dataAccessLabel(user) {
  const mode = user?.data_access_mode || "own";
  if (mode === "all") return l1T("users.scope.allData");
  if (mode === "own") return l1T("users.scope.ownData");
  const names = (user?.data_access_representatives || []).map(item => item.full_name).filter(Boolean);
  return names.length ? l1T("users.scope.ownPlus", { names: names.join("، ") }) : l1T("users.scope.ownData");
}

function syncUserDataAccessFields() {
  const mode = document.getElementById("userDataAccessMode")?.value || "own";
  const label = document.getElementById("userAllowedRepresentativesLabel");
  if (label) label.classList.toggle("hidden", mode !== "selected");
  if (mode === "selected") {
    filterAllowedRepresentativesList();
    updateAllowedRepresentativesCount();
  }
}

function selectedAllowedRepresentativeIds() {
  return [...document.querySelectorAll('#userAllowedRepresentativesList input[type="checkbox"]:checked')]
    .map(input => input.value)
    .filter(Boolean);
}

function updateAllowedRepresentativesCount() {
  const count = selectedAllowedRepresentativeIds().length;
  const element = document.getElementById("userAllowedRepresentativesCount");
  if (element) element.textContent = l1T("users.selection.count", { count });
}

function selectedInstallationRepresentativeIds() {
  return [...document.querySelectorAll('#userInstallationRepresentativesList input[type="checkbox"]:checked')]
    .map(input => input.value)
    .filter(Boolean);
}

function updateInstallationRepresentativesCount() {
  const count = selectedInstallationRepresentativeIds().length;
  const element = document.getElementById("userInstallationRepresentativesCount");
  if (element) element.textContent = l1T("users.selection.count", { count });
}

function filterInstallationRepresentativesList() {
  const query = (document.getElementById("userInstallationRepresentativesSearch")?.value || "").trim().toLowerCase();
  document.querySelectorAll("#userInstallationRepresentativesList .representative-check-item").forEach(item => {
    item.classList.toggle("hidden", Boolean(query) && !String(item.dataset.representativeName || "").includes(query));
  });
}

function renderInstallationRepresentativesChecklist(selectedIds = null) {
  const list = document.getElementById("userInstallationRepresentativesList");
  if (!list) return;
  const currentIds = selectedIds instanceof Set
    ? selectedIds
    : new Set(selectedInstallationRepresentativeIds());
  list.innerHTML = representativeRecords.length
    ? representativeRecords.map(rep => `
      <label class="representative-check-item" data-representative-name="${escapeHtml(String(rep.full_name || '').toLowerCase())}">
        <input class="representative-check-input" type="checkbox" value="${escapeHtml(rep.id)}" ${currentIds.has(rep.id) ? "checked" : ""}>
        <span class="representative-check-name">${escapeHtml(rep.full_name)}</span>
      </label>`).join("")
    : `<div class="representatives-checklist-empty">${escapeHtml(l1T("users.list.noRepresentatives"))}</div>`;
  filterInstallationRepresentativesList();
  updateInstallationRepresentativesCount();
}

function syncUserInstallationAccessFields() {
  const mode = document.getElementById("userInstallationAccessMode")?.value || "own";
  const tools = document.getElementById("userInstallationRepresentativesTools");
  const list = document.getElementById("userInstallationRepresentativesList");
  const showSelected = mode === "selected";
  tools?.classList.toggle("hidden", !showSelected);
  list?.classList.toggle("hidden", !showSelected);
  if (showSelected) {
    filterInstallationRepresentativesList();
    updateInstallationRepresentativesCount();
  }
}

function setInstallationRepresentativesSelection(mode) {
  const linkedRepresentativeId = document.getElementById("userRepresentative")?.value || "";
  document.querySelectorAll('#userInstallationRepresentativesList input[type="checkbox"]').forEach(input => {
    if (mode === "all") input.checked = true;
    else if (mode === "none") input.checked = false;
    else input.checked = Boolean(linkedRepresentativeId) && input.value === linkedRepresentativeId;
  });
  updateInstallationRepresentativesCount();
}

function renderAllowedRepresentativesChecklist(selectedIds = null) {
  const list = document.getElementById("userAllowedRepresentativesList");
  if (!list) return;
  const currentIds = selectedIds instanceof Set
    ? selectedIds
    : new Set(selectedAllowedRepresentativeIds());
  list.innerHTML = representativeRecords.length
    ? representativeRecords.map(rep => `
      <label class="representative-check-item" data-representative-name="${escapeHtml(String(rep.full_name || '').toLowerCase())}">
        <input class="representative-check-input" type="checkbox" value="${escapeHtml(rep.id)}" ${currentIds.has(rep.id) ? "checked" : ""}>
        <span class="representative-check-name">${escapeHtml(rep.full_name)}</span>
      </label>`).join("")
    : `<div class="representatives-checklist-empty">${escapeHtml(l1T("users.list.noRepresentatives"))}</div>`;
  filterAllowedRepresentativesList();
  updateAllowedRepresentativesCount();
}

function filterAllowedRepresentativesList() {
  const query = (document.getElementById("userAllowedRepresentativesSearch")?.value || "").trim().toLowerCase();
  document.querySelectorAll("#userAllowedRepresentativesList .representative-check-item").forEach(item => {
    item.classList.toggle("hidden", Boolean(query) && !String(item.dataset.representativeName || "").includes(query));
  });
}

function setAllowedRepresentativesSelection(mode) {
  const linkedRepresentativeId = document.getElementById("userRepresentative")?.value || "";
  document.querySelectorAll('#userAllowedRepresentativesList input[type="checkbox"]').forEach(input => {
    if (mode === "all") input.checked = true;
    else if (mode === "none") input.checked = false;
    else input.checked = Boolean(linkedRepresentativeId) && input.value === linkedRepresentativeId;
  });
  updateAllowedRepresentativesCount();
}

function populateSecurityOptions() {
  const roles = (window.CustomerPermissions?.roleOptions || []).map(role => ({ label: roleLabel(role), value: role }));
  replaceSelectOptions(document.getElementById("userRole"), roles);
  replaceSelectOptions(document.getElementById("usersRoleFilter"), roles, l1T("users.filter.allRoles"), document.getElementById("usersRoleFilter")?.value || "");
  replaceSelectOptions(document.getElementById("permissionsRoleSelect"), roles, null, document.getElementById("permissionsRoleSelect")?.value || "sales_manager");
  replaceSelectOptions(
    document.getElementById("userRepresentative"),
    representativeRecords.map(rep => ({ label: rep.full_name, value: rep.id })),
    l1T("users.dialog.noLink"),
    document.getElementById("userRepresentative")?.value || ""
  );
  replaceSelectOptions(
    document.getElementById("userInstallationTeam"),
    installationTeamRecords.map(team => ({ label: team.name, value: team.id })),
    l1T("users.dialog.chooseTeam"),
    document.getElementById("userInstallationTeam")?.value || ""
  );
  renderAllowedRepresentativesChecklist();
  renderInstallationRepresentativesChecklist();
}

async function loadUsersFromSupabase(force = false) {
  if (usersLoading || (usersLoaded && !force) || !window.UsersService) return;
  usersLoading = true;
  showDataStatus("usersStatus", l1T("users.status.loading"), "info");
  try {
    [userRecords, installationTeamRecords] = await Promise.all([
      window.UsersService.listUsers(),
      window.UsersService.listInstallationTeams()
    ]);
    populateSecurityOptions();
    usersLoaded = true;
    showDataStatus("usersStatus", "");
    renderUsers();
  } catch (error) {
    showDataStatus("usersStatus", error.message || l1T("users.error.load", { error: "" }).replace(/:\s*$/, ""), "error");
  } finally {
    usersLoading = false;
  }
}

function renderUsers() {
  const body = document.getElementById("usersTableBody");
  if (!body) return;
  const search = (document.getElementById("usersSearch")?.value || "").trim().toLowerCase();
  const role = document.getElementById("usersRoleFilter")?.value || "";
  const status = document.getElementById("usersStatusFilter")?.value || "";
  const rows = userRecords.filter(user => {
    const matchesText = !search || `${user.full_name || ""} ${user.email || ""}`.toLowerCase().includes(search);
    const matchesRole = !role || user.role === role;
    const matchesStatus = !status || (status === "active" ? user.is_active : !user.is_active);
    return matchesText && matchesRole && matchesStatus;
  });

  body.innerHTML = rows.length ? rows.map(user => `
    <tr>
      <td><strong>${escapeHtml(user.full_name || l1T("users.common.noName"))}</strong></td>
      <td>${escapeHtml(user.email || "—")}</td>
      <td><span class="badge">${escapeHtml(roleLabel(user.role))}</span></td>
      <td>${escapeHtml(user.representative?.full_name || "—")}</td>
      <td><span class="data-access-badge" title="${escapeHtml(dataAccessLabel(user))}">${escapeHtml(dataAccessLabel(user))}</span></td>
      <td><span class="record-status ${user.is_active ? "active" : "inactive"}">${user.is_active ? l1T("users.status.active") : l1T("users.status.inactive")}</span></td>
      <td>${user.last_login_at ? l1DateTime(user.last_login_at) : l1T("users.lastLogin.never")}</td>
      <td><div class="row-actions"><button class="edit-btn" data-edit-user="${user.id}">${escapeHtml(l1T("users.action.edit"))}</button><button class="secondary-btn compact-btn" data-reset-password="${user.id}">${escapeHtml(l1T("users.action.tempPassword"))}</button></div></td>
    </tr>`).join("") : `<tr><td colspan="8" class="empty-state">${escapeHtml(l1T("users.empty.noResults"))}</td></tr>`;
}

function syncInstallationTechnicianBindingFields() {
  const isTeamOperatorRole = (document.getElementById("userRole")?.value || "") === "viewer";
  const shell = document.getElementById("userInstallationTechnicianBinding");
  shell?.classList.toggle("hidden", !isTeamOperatorRole);

  const representativeField = document.getElementById("userRepresentative")?.closest("label");
  representativeField?.classList.toggle("hidden", isTeamOperatorRole);

  const dataAccessField = document.getElementById("userDataAccessMode")?.closest("label");
  dataAccessField?.classList.toggle("hidden", isTeamOperatorRole);
  document.getElementById("userAllowedRepresentativesLabel")?.classList.toggle("hidden", isTeamOperatorRole || (document.getElementById("userDataAccessMode")?.value || "") !== "selected");

  const installationAccessField = document.getElementById("userInstallationAccessMode")?.closest("label");
  installationAccessField?.classList.toggle("hidden", isTeamOperatorRole);
  document.getElementById("userInstallationRepresentativesLabel")?.classList.toggle("hidden", isTeamOperatorRole || (document.getElementById("userInstallationAccessMode")?.value || "") !== "selected");

  const team = document.getElementById("userInstallationTeam");
  if (team) team.required = isTeamOperatorRole;

  if (isTeamOperatorRole) {
    if (document.getElementById("userRepresentative")) document.getElementById("userRepresentative").value = "";
    if (document.getElementById("userDataAccessMode")) document.getElementById("userDataAccessMode").value = "selected";
    if (document.getElementById("userInstallationAccessMode")) document.getElementById("userInstallationAccessMode").value = "own";
    document.querySelectorAll('#userAllowedRepresentativesList input[type="checkbox"], #userInstallationRepresentativesList input[type="checkbox"]').forEach(input => { input.checked = false; });
  }
}

function openUserDialog(user = null) {
  const action = user ? "edit" : "add";
  if (!requireScreenAction("users", action, user ? l1T("users.permission.edit") : l1T("users.permission.add"))) return;
  editingUserId = user?.id || null;
  document.getElementById("userDialogTitle").textContent = user ? l1T("users.dialog.editTitle") : l1T("users.dialog.addTitle");
  document.getElementById("userFullName").value = user?.full_name || "";
  document.getElementById("userEmail").value = user?.email || "";
  document.getElementById("userEmail").disabled = Boolean(user);
  document.getElementById("userPassword").value = "";
  document.getElementById("userPassword").required = !user;
  document.getElementById("userPasswordLabel").classList.toggle("hidden", Boolean(user));
  document.getElementById("userRole").value = user?.role || "viewer";
  document.getElementById("userInstallationTeam").value = user?.installation_technician_binding?.installation_team_id || "";
  document.getElementById("userInstallationTechnicianName").value = user?.installation_technician_binding?.technician_name || user?.full_name || "";
  syncInstallationTechnicianBindingFields();
  document.getElementById("userRepresentative").value = user?.representative_id || "";
  document.getElementById("userDataAccessMode").value = user?.data_access_mode || (user?.representative_id ? "own" : "selected");
  const allowedIds = new Set((user?.data_access_representatives || []).map(item => item.id));
  document.getElementById("userAllowedRepresentativesSearch").value = "";
  renderAllowedRepresentativesChecklist(allowedIds);
  syncUserDataAccessFields();
  document.getElementById("userInstallationAccessMode").value = user?.installation_access_mode || (user?.role === "super_admin" ? "all" : "own");
  const installationAllowedIds = new Set((user?.installation_access_representatives || []).map(item => item.id));
  document.getElementById("userInstallationRepresentativesSearch").value = "";
  renderInstallationRepresentativesChecklist(installationAllowedIds);
  syncUserInstallationAccessFields();
  document.getElementById("userActive").value = String(user?.is_active ?? true);
  document.getElementById("userMustChangePassword").value = String(user?.must_change_password ?? true);
  document.getElementById("userDefaultLanguage").value = user?.default_language === "en" ? "en" : "ar";
  document.getElementById("userDialog").showModal();
}

function closeUserDialog() {
  document.getElementById("userDialog").close();
  document.getElementById("userForm").reset();
  document.getElementById("userEmail").disabled = false;
  editingUserId = null;
}

async function saveUserForm(event) {
  const action = editingUserId ? "edit" : "add";
  if (!requireScreenAction("users", action, l1T("users.permission.save"))) return;
  event.preventDefault();
  const button = event.submitter;
  try {
    if (button) { button.disabled = true; button.textContent = l1T("users.status.saving"); }
    const payload = {
      id: editingUserId,
      fullName: document.getElementById("userFullName").value,
      email: document.getElementById("userEmail").value,
      password: document.getElementById("userPassword").value,
      role: document.getElementById("userRole").value,
      representativeId: document.getElementById("userRole").value === "viewer" ? null : (document.getElementById("userRepresentative").value || null),
      accessMode: document.getElementById("userRole").value === "viewer" ? "selected" : document.getElementById("userDataAccessMode").value,
      allowedRepresentativeIds: document.getElementById("userRole").value === "viewer" ? [] : selectedAllowedRepresentativeIds(),
      installationAccessMode: document.getElementById("userRole").value === "viewer" ? "own" : document.getElementById("userInstallationAccessMode").value,
      allowedInstallationRepresentativeIds: document.getElementById("userRole").value === "viewer" ? [] : selectedInstallationRepresentativeIds(),
      installationTeamId: document.getElementById("userInstallationTeam").value || null,
      installationTechnicianName: document.getElementById("userRole").value === "viewer" ? document.getElementById("userFullName").value.trim() : document.getElementById("userInstallationTechnicianName").value.trim(),
      isActive: document.getElementById("userActive").value === "true",
      mustChangePassword: document.getElementById("userMustChangePassword").value === "true",
      defaultLanguage: document.getElementById("userDefaultLanguage").value === "en" ? "en" : "ar"
    };
    if (payload.role !== "viewer" && payload.accessMode === "selected" && !payload.representativeId && payload.allowedRepresentativeIds.length === 0) {
      throw new Error(l1T("users.validation.dataScope"));
    }
    if (payload.role !== "viewer" && payload.installationAccessMode === "selected" && !payload.representativeId && payload.allowedInstallationRepresentativeIds.length === 0) {
      throw new Error(l1T("users.validation.appointmentScope"));
    }
    if (payload.role === "viewer" && !payload.installationTeamId) {
      throw new Error(l1T("users.error.chooseTeam"));
    }
    if (editingUserId) await window.UsersService.updateUser(payload);
    else await window.UsersService.createUser(payload);
    closeUserDialog();
    usersLoaded = false;
    await loadUsersFromSupabase(true);
  } catch (error) {
    alert(error.message || l1T("users.error.save"));
  } finally {
    if (button) { button.disabled = false; button.textContent = l1T("users.action.save"); }
  }
}

async function resetUserPassword(userId) {
  if (!requireScreenAction("users", "edit", l1T("users.permission.resetPassword"))) return;
  const password = prompt(l1T("users.password.prompt"));
  if (!password) return;
  if (password.length < 8) return alert(l1T("users.password.tooShort"));
  try {
    await window.UsersService.resetPassword(userId, password);
    alert(l1T("users.password.updated"));
  } catch (error) {
    alert(error.message || l1T("users.password.resetError"));
  }
}

async function loadPermissionsMatrix(force = false) {
  if (permissionsLoaded && !force) return;
  showDataStatus("permissionsStatus", l1T("permissions.status.loading"), "info");
  try {
    permissionScreens = await window.PermissionsService.listScreens();
    permissionsLoaded = true;
    await loadRolePermissions(document.getElementById("permissionsRoleSelect")?.value || "sales_manager");
    showDataStatus("permissionsStatus", "");
  } catch (error) {
    showDataStatus("permissionsStatus", error.message || l1T("permissions.error.loadFallback"), "error");
  }
}

async function loadRolePermissions(role) {
  rolePermissionRows = await window.PermissionsService.getRolePermissions(role);
  renderPermissionsMatrix(role);
}

function renderPermissionsMatrix(role) {
  const container = document.getElementById("permissionsMatrix");
  if (!container) return;
  const map = new Map(rolePermissionRows.map(row => [row.screen_key, row]));
  const groups = [...new Set(permissionScreens.map(screen => screen.group_name))];
  container.innerHTML = groups.map(group => `
    <section class="permission-group"><h4>${escapeHtml(group)}</h4><div class="permission-table">
      <div class="permission-row permission-header"><strong>${escapeHtml(l1T("permissions.column.screen"))}</strong><span>${escapeHtml(l1T("permissions.action.view"))}</span><span>${escapeHtml(l1T("permissions.action.add"))}</span><span>${escapeHtml(l1T("permissions.action.edit"))}</span><span>${escapeHtml(l1T("permissions.action.delete"))}</span><span>${escapeHtml(l1T("permissions.action.export"))}</span></div>
      ${permissionScreens.filter(screen => screen.group_name === group).map(screen => {
        const row = map.get(screen.screen_key) || {};
        const am1AdminOnly = screen.screen_key === "attachmentManagement";
        return `<div class="permission-row" data-screen-key="${screen.screen_key}"><strong>${escapeHtml(am1AdminOnly ? l1T("attachments.page.title") : screen.group_name === "DAFTRA & Business Intelligence" ? l1T(`daftra.${screen.screen_key}.title`) : screen.screen_name)}${am1AdminOnly ? `<small>${escapeHtml(l1T("attachments.adminOnly"))}</small>` : ""}</strong>${
          ["can_view","can_add","can_edit","can_delete","can_export"].map(key =>
            `<input type="checkbox" data-permission="${key}" ${(role === "super_admin" || (!am1AdminOnly && row[key])) ? "checked" : ""} ${(role === "super_admin" || am1AdminOnly) ? "disabled" : ""}>`
          ).join("")
        }</div>`;
      }).join("")}
    </div></section>`).join("");
}

async function savePermissions() {
  if (!requireScreenAction("permissions", "edit", l1T("permissions.permission.edit"))) return;
  const role = document.getElementById("permissionsRoleSelect").value;
  if (role === "super_admin") return alert(l1T("permissions.superAdminAll"));
  const rows = [...document.querySelectorAll(".permission-row[data-screen-key]")].map(row => ({
    screenKey: row.dataset.screenKey,
    canView: row.querySelector('[data-permission="can_view"]').checked,
    canAdd: row.querySelector('[data-permission="can_add"]').checked,
    canEdit: row.querySelector('[data-permission="can_edit"]').checked,
    canDelete: row.querySelector('[data-permission="can_delete"]').checked,
    canExport: row.querySelector('[data-permission="can_export"]').checked
  }));
  try {
    rolePermissionRows = await window.PermissionsService.saveRolePermissions(role, rows);
    renderPermissionsMatrix(role);
    if (window.CustomerPermissions?.currentRole?.() === role) {
      await window.CustomerPermissions.loadCurrentPermissions();
      if (window.PermissionEngine?.refresh) {
        window.PermissionEngine.refresh({ validateCurrentView: true });
      } else {
        window.CustomerPermissions.applyScreenVisibility();
        window.CustomerPermissions.applyActionVisibility();
      }
    }
    showDataStatus("permissionsStatus", l1T("permissions.status.saved"), "success");
  } catch (error) {
    showDataStatus("permissionsStatus", error.message || l1T("permissions.error.saveFallback"), "error");
  }
}

async function loadActivity(force = false) {
  if (activityLoaded && !force) return;
  showDataStatus("activityStatus", l1T("activityLog.status.loading"), "info");
  try {
    activityRecords = await window.ActivityService.listActivity();
    activityLoaded = true;
    showDataStatus("activityStatus", "");
    renderActivity();
  } catch (error) {
    showDataStatus("activityStatus", error.message || l1T("activityLog.error.loadFallback"), "error");
  }
}

function renderActivity() {
  const body = document.getElementById("activityTableBody");
  if (!body) return;
  const search = (document.getElementById("activitySearch")?.value || "").toLowerCase();
  const action = document.getElementById("activityActionFilter")?.value || "";
  const rows = activityRecords.filter(item => {
    const text = `${item.user?.full_name || ""} ${item.user?.email || ""} ${item.action} ${item.entity_type} ${JSON.stringify(item.new_data || {})}`.toLowerCase();
    return (!search || text.includes(search)) && (!action || item.action === action);
  });
  body.innerHTML = rows.length ? rows.map(item => `<tr><td>${escapeHtml(item.user?.full_name || item.user?.email || l1T("activityLog.user.deleted"))}</td><td><span class="badge">${escapeHtml(item.action)}</span></td><td>${escapeHtml(item.entity_type)}</td><td class="activity-details">${escapeHtml(JSON.stringify(item.new_data || {}))}</td><td>${l1DateTime(item.created_at)}</td></tr>`).join("") : `<tr><td colspan="5" class="empty-state">${escapeHtml(l1T("activityLog.empty.noMatches"))}</td></tr>`;
}

function canScreenAction(screenKey, action = "view") {
  return window.PermissionEngine?.can?.(screenKey, action)
    ?? window.CustomerPermissions?.canScreen?.(screenKey, action)
    ?? false;
}

function downloadJsonFile(fileName, payload) {
  const blob = new Blob([JSON.stringify(payload, null, 2)], {
    type: "application/json;charset=utf-8"
  });
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = fileName;
  document.body.appendChild(link);
  link.click();
  link.remove();
  URL.revokeObjectURL(url);
}

function backupOperationLabel(value) {
  return value === "export" ? l1T("backups.operation.export") : value === "restore" ? l1T("backups.operation.restore") : value;
}

async function exportBackup() {
  if (!requireScreenAction("backups", "export", l1T("backups.permission.export"))) return;

  const buttons = [
    document.getElementById("createBackupBtn"),
    document.getElementById("downloadBackupBtn")
  ].filter(Boolean);

  buttons.forEach(button => {
    button.disabled = true;
    button.textContent = l1T("backups.status.preparing");
  });

  showDataStatus("backupStatus", l1T("backups.status.collecting"), "info");

  try {
    const result = await window.BackupService.createBackup();
    downloadJsonFile(result.file_name, result.backup);
    showDataStatus(
      "backupStatus",
      l1T("backups.status.exportSuccess", { count: result.total_records }),
      "success"
    );
    backupHistoryLoaded = false;
    await loadBackupHistory(true);
  } catch (error) {
    showDataStatus("backupStatus", error.message || l1T("backups.error.createFallback"), "error");
  } finally {
    buttons.forEach((button, index) => {
      button.disabled = false;
      button.textContent = index === 0 ? l1T("backups.action.create") : l1T("backups.action.download");
    });
  }
}

async function inspectBackupFile(file) {
  selectedBackupPayload = null;
  document.getElementById("restoreBackupBtn").disabled = true;

  if (!file) {
    document.getElementById("backupInspectionPanel").classList.add("hidden");
    return;
  }

  showDataStatus("backupStatus", l1T("backups.status.reading"), "info");

  try {
    const text = await file.text();
    const payload = JSON.parse(text);
    const result = await window.BackupService.validateBackup(payload);

    selectedBackupPayload = payload;
    document.getElementById("restoreBackupBtn").disabled = !canScreenAction("backups", "edit");
    document.getElementById("backupInspectionPanel").classList.remove("hidden");
    document.getElementById("backupInspectionSummary").textContent =
      l1T("backups.inspect.valid", { version: result.version, count: result.total_records });

    document.getElementById("backupTableCounts").innerHTML =
      Object.entries(result.table_counts)
        .map(([table, count]) => `
          <article><span>${escapeHtml(table)}</span><strong>${count}</strong></article>
        `).join("");

    showDataStatus("backupStatus", l1T("backups.inspect.success"), "success");
  } catch (error) {
    document.getElementById("backupInspectionPanel").classList.add("hidden");
    showDataStatus("backupStatus", error.message || l1T("backups.inspect.invalid"), "error");
  }
}

async function restoreSelectedBackup() {
  if (!selectedBackupPayload) {
    alert(l1T("backups.restore.selectFirst"));
    return;
  }

  const phrase = prompt(l1T("backups.restore.confirmPhrase"));
  if (phrase !== "RESTORE PETATOE DATA") {
    alert(l1T("backups.restore.phraseMismatch"));
    return;
  }

  if (!confirm(l1T("backups.restore.confirmReplace"))) {
    return;
  }

  const button = document.getElementById("restoreBackupBtn");
  button.disabled = true;
  button.textContent = l1T("backups.restore.running");
  showDataStatus("backupStatus", l1T("backups.restore.progress"), "info");

  try {
    const result = await window.BackupService.restoreBackup(
      selectedBackupPayload,
      phrase
    );

    showDataStatus(
      "backupStatus",
      l1T("backups.restore.success", { count: result.total_records }),
      "success"
    );

    customersLoaded = false;
    followupsLoaded = false;
    quotationsLoaded = false;
    referenceDataLoaded = false;
    usersLoaded = false;
    backupHistoryLoaded = false;

    await loadReferenceDataFromSupabase(true);
    await loadCustomersFromSupabase(true);
    await loadFollowupsFromSupabase(true);
    await loadQuotationsFromSupabase(true);
    await loadUsersFromSupabase(true);
    await loadBackupHistory(true);
  } catch (error) {
    showDataStatus("backupStatus", error.message || l1T("backups.restore.failed"), "error");
  } finally {
    button.disabled = false;
    button.textContent = l1T("backups.action.restore");
  }
}

async function loadBackupHistory(force = false) {
  if (backupHistoryLoaded && !force) return;
  if (!window.BackupService) return;

  try {
    backupHistoryRecords = await window.BackupService.listHistory();
    backupHistoryLoaded = true;
    renderBackupHistory();
  } catch (error) {
    showDataStatus("backupStatus", error.message || l1T("backups.history.loadError"), "error");
  }
}

function renderBackupHistory() {
  const body = document.getElementById("backupHistoryBody");
  if (!body) return;

  body.innerHTML = backupHistoryRecords.length
    ? backupHistoryRecords.map(item => `
      <tr>
        <td><span class="badge">${escapeHtml(backupOperationLabel(item.operation_type))}</span></td>
        <td>${escapeHtml(item.file_name || "—")}</td>
        <td>${Number(item.total_records || 0)}</td>
        <td>${escapeHtml(item.user?.full_name || item.user?.email || "—")}</td>
        <td><span class="record-status ${item.status === "completed" ? "active" : "inactive"}">${escapeHtml(item.status === "completed" ? l1T("backups.status.completed") : item.status === "failed" ? l1T("backups.status.failed") : String(item.status || "—"))}</span></td>
        <td>${l1DateTime(item.created_at)}</td>
      </tr>
    `).join("")
    : `<tr><td colspan="6" class="empty-state">${escapeHtml(l1T("backups.history.empty"))}</td></tr>`;
}

async function loadSystemSettings(force = false) {
  if (systemSettingsLoaded && !force) return;
  if (!window.SystemSettingsService) return;

  showDataStatus("systemSettingsStatus", l1T("systemSettings.status.loading"), "info");

  try {
    const settings = await window.SystemSettingsService.loadSettings();

    document.getElementById("companyNameAr").value = settings.company_name_ar || "شركة كيوم للتجارة";
    document.getElementById("companyNameEn").value = settings.company_name_en || "PETATOE";
    document.getElementById("companyEmail").value = settings.company_email || "";
    document.getElementById("companyPhone").value = settings.company_phone || "";
    document.getElementById("companyAddress").value = settings.company_address || "";
    document.getElementById("systemCurrency").value = settings.currency || "SAR";
    document.getElementById("systemTimezone").value = settings.timezone || "Asia/Riyadh";
    document.getElementById("systemPageSize").value = settings.page_size || "10";
    document.getElementById("systemSessionTimeout").value =
      settings.session_timeout_minutes || "480";

    systemSettingsLoaded = true;
    showDataStatus("systemSettingsStatus", "");
  } catch (error) {
    showDataStatus(
      "systemSettingsStatus",
      error.message || l1T("systemSettings.error.loadFallback"),
      "error"
    );
  }
}

async function saveSystemSettings(event) {
  event?.preventDefault();

  if (!requireScreenAction("systemSettings", "edit", l1T("systemSettings.permission.edit"))) return;

  const button = document.getElementById("saveSystemSettingsBtn");
  button.disabled = true;
  button.textContent = l1T("systemSettings.status.saving");

  try {
    const settings = {
      company_name_ar: document.getElementById("companyNameAr").value.trim(),
      company_name_en: document.getElementById("companyNameEn").value.trim(),
      company_email: document.getElementById("companyEmail").value.trim(),
      company_phone: document.getElementById("companyPhone").value.trim(),
      company_address: document.getElementById("companyAddress").value.trim(),
      currency: document.getElementById("systemCurrency").value,
      timezone: document.getElementById("systemTimezone").value,
      page_size: document.getElementById("systemPageSize").value,
      session_timeout_minutes: document.getElementById("systemSessionTimeout").value
    };

    await window.SystemSettingsService.saveSettings(settings);
    showDataStatus("systemSettingsStatus", l1T("systemSettings.status.saved"), "success");

    const brand = document.querySelector(".sidebar-brand strong");
    if (brand && settings.company_name_en) brand.textContent = settings.company_name_en;
  } catch (error) {
    showDataStatus(
      "systemSettingsStatus",
      error.message || l1T("systemSettings.error.saveFallback"),
      "error"
    );
  } finally {
    button.disabled = false;
    button.textContent = l1T("systemSettings.action.save");
  }
}

function formatDuration(milliseconds) {
  const ms = Math.max(0, Number(milliseconds || 0));
  if (ms < 1000) return `${Math.round(ms)} ms`;
  if (ms < 60000) return `${(ms / 1000).toFixed(1)} s`;

  const minutes = Math.floor(ms / 60000);
  const seconds = Math.floor((ms % 60000) / 1000);
  return l1T("performance.duration.minutesSeconds", { minutes, seconds });
}

function shortRequestName(url) {
  try {
    const parsed = new URL(url, location.origin);
    return `${parsed.pathname}${parsed.search}`.slice(0, 100);
  } catch {
    return String(url || "unknown").slice(0, 100);
  }
}

function renderPerformanceMonitor() {
  const summary = window.PerformanceMonitor?.summarize?.();
  if (!summary) return;

  const setText = (id, value) => {
    const element = document.getElementById(id);
    if (element) element.textContent = value;
  };

  setText(
    "performancePageLoad",
    summary.navigation.pageLoadMs
      ? formatDuration(summary.navigation.pageLoadMs)
      : l1T("performance.value.unavailable")
  );
  setText(
    "performanceDomReady",
    l1T("performance.domReady", { value: summary.navigation.domReadyMs ? formatDuration(summary.navigation.domReadyMs) : l1T("performance.value.unavailable") })
  );
  setText("performanceApiRequests", String(summary.requestsTotal));
  setText("performanceFailedRequests", l1T("performance.failedRequests", { count: summary.failedRequests }));
  setText(
    "performanceAverageResponse",
    summary.requestsTotal
      ? formatDuration(summary.averageResponseMs)
      : l1T("performance.noRequests")
  );
  setText(
    "performanceSlowestResponse",
    l1T("performance.slowest", { value: summary.slowestResponseMs ? formatDuration(summary.slowestResponseMs) : "—" })
  );

  setText(
    "performanceNetworkStatus",
    summary.network.online ? l1T("performance.network.online") : l1T("performance.network.offline")
  );

  const connectionDetails = [
    summary.network.effectiveType !== "unknown"
      ? summary.network.effectiveType
      : null,
    summary.network.downlinkMbps
      ? `${summary.network.downlinkMbps} Mbps`
      : null,
    summary.network.rttMs
      ? `RTT ${summary.network.rttMs} ms`
      : null
  ].filter(Boolean).join(" — ");

  setText(
    "performanceConnectionType",
    l1T("performance.connection", { value: connectionDetails || l1T("performance.value.unavailable") })
  );

  if (summary.memory) {
    setText(
      "performanceMemoryUsage",
      l1T("performance.memory.used", { value: formatBytes(summary.memory.usedBytes) })
    );
    setText(
      "performanceMemoryLimit",
      l1T("performance.memory.limit", { value: formatBytes(summary.memory.limitBytes) })
    );
  } else {
    setText("performanceMemoryUsage", l1T("performance.memory.unsupported"));
    setText("performanceMemoryLimit", l1T("performance.memory.limit", { value: l1T("performance.value.unavailable") }));
  }

  setText(
    "performanceLastUpdated",
    new Date(summary.lastUpdatedAt).toLocaleTimeString(l1Locale())
  );
  setText(
    "performanceSessionDuration",
    l1T("performance.session", { value: formatDuration(summary.sessionDurationMs) })
  );

  const slowRequests = document.getElementById("performanceSlowRequests");
  if (slowRequests) {
    slowRequests.innerHTML = summary.slowestRequests.length
      ? summary.slowestRequests.map(item => `
        <div class="performance-request-item">
          <div>
            <strong>${escapeHtml(item.method)} ${escapeHtml(shortRequestName(item.url))}</strong>
            <small>${item.status || "Network Error"} — ${new Date(item.timestamp).toLocaleTimeString(l1Locale())}</small>
          </div>
          <b class="${item.ok ? "" : "performance-failed"}">${formatDuration(item.durationMs)}</b>
        </div>
      `).join("")
      : `<div class="empty-state">${escapeHtml(l1T("performance.empty.requests"))}</div>`;
  }

  const renderList = document.getElementById("performanceScreenRenders");
  if (renderList) {
    renderList.innerHTML = summary.screenRenders.length
      ? summary.screenRenders.map(item => `
        <div class="performance-request-item">
          <div>
            <strong>${escapeHtml(l1ScreenName(item.screen))}</strong>
            <small>${escapeHtml(l1T("performance.render.summary", { count: item.count, max: formatDuration(item.maxMs) }))}</small>
          </div>
          <b>${formatDuration(item.averageMs)}</b>
        </div>
      `).join("")
      : `<div class="empty-state">${escapeHtml(l1T("performance.empty.renders"))}</div>`;
  }
}

function healthStatusItem(label, value, ok = true, detail = "") {
  return `<div class="health-list-item"><span class="health-indicator ${ok ? "ok" : "warn"}"></span><div><strong>${escapeHtml(label)}</strong>${detail ? `<small>${escapeHtml(detail)}</small>` : ""}</div><b>${escapeHtml(String(value))}</b></div>`;
}

function formatBytes(bytes) {
  const value = Number(bytes || 0);
  if (value < 1024) return `${value} B`;
  if (value < 1024 ** 2) return `${(value / 1024).toFixed(1)} KB`;
  if (value < 1024 ** 3) return `${(value / 1024 ** 2).toFixed(1)} MB`;
  return `${(value / 1024 ** 3).toFixed(2)} GB`;
}

function calculateHealthScore(snapshot) {
  const performanceSummary = window.PerformanceMonitor?.summarize?.() || {};
  const evaluation = window.HealthAlertsEngine?.evaluate?.(
    snapshot,
    performanceSummary
  );
  return evaluation?.score ?? 0;
}

async function loadSystemHealth(force = false, options = {}) {
  if (systemHealthLoading || (!force && systemHealthSnapshot)) return;
  if (!window.SystemHealthService) return;
  if (!canScreenAction("systemHealth", "view")) {
    showDataStatus("systemHealthStatus", l1T("systemHealth.permission.view"), "error");
    return;
  }

  systemHealthLoading = true;
  showDataStatus("systemHealthStatus", l1T("systemHealth.status.running"), "info");
  try {
    const healthPromise = window.SystemHealthService.getSnapshot();
    const canLoadRetention = currentRole() === "super_admin" && window.SystemHealthService.getSyncRetentionObservability;
    const refreshRetention = Boolean(canLoadRetention) && (
      options.refreshRetention === true
      || !syncRetentionObservabilitySnapshot
      || Date.now() - syncRetentionObservabilityLoadedAt >= 120000
    );
    const retentionPromise = canLoadRetention
      ? (refreshRetention ? window.SystemHealthService.getSyncRetentionObservability() : Promise.resolve(syncRetentionObservabilitySnapshot))
      : Promise.resolve(null);
    const [healthResult, retentionResult] = await Promise.allSettled([healthPromise, retentionPromise]);
    if (healthResult.status !== "fulfilled") throw healthResult.reason;
    systemHealthSnapshot = healthResult.value;
    syncRetentionObservabilitySnapshot = retentionResult.status === "fulfilled" ? retentionResult.value : null;
    if (refreshRetention && retentionResult.status === "fulfilled") syncRetentionObservabilityLoadedAt = Date.now();
    syncRetentionObservabilityError = retentionResult.status === "rejected"
      ? (retentionResult.reason?.message || "تعذر تحميل حالة المزامنة والاحتفاظ.")
      : "";
    renderSystemHealth();
    showDataStatus("systemHealthStatus", "");
  } catch (error) {
    showDataStatus("systemHealthStatus", error.message || l1T("systemHealth.error.fallback"), "error");
  } finally {
    systemHealthLoading = false;
  }
}

function renderSystemHealth() {
  const s = systemHealthSnapshot;
  if (!s) return;

  const performanceSummary = window.PerformanceMonitor?.summarize?.() || {};
  const healthEvaluation = window.HealthAlertsEngine?.evaluate?.(
    s,
    performanceSummary
  );

  const score = healthEvaluation?.score ?? calculateHealthScore(s);
  const label = healthEvaluation?.level?.key
    ? l1T(`systemHealth.level.${healthEvaluation.level.key === "healthy" ? "excellent" : healthEvaluation.level.key}`)
    : (score >= 90 ? l1T("systemHealth.level.excellent") : score >= 75 ? l1T("systemHealth.level.good") : score >= 60 ? l1T("systemHealth.level.warning") : l1T("systemHealth.level.critical"));
  document.getElementById("healthScoreValue").textContent = `${score}%`;
  document.getElementById("healthScoreRing").style.setProperty("--health-score", `${score * 3.6}deg`);
  document.getElementById("healthOverallLabel").textContent = l1T("systemHealth.overall", { label });
  document.getElementById("healthLastChecked").textContent = l1T("systemHealth.lastChecked", { value: l1DateTime(new Date()) });
  document.getElementById("healthDatabaseStatus").textContent = s.database_online ? l1T("systemHealth.status.connected") : l1T("systemHealth.status.disconnected");
  document.getElementById("healthDatabaseLatency").textContent = l1T("systemHealth.latency", { value: s.latency_ms });
  document.getElementById("healthUsersTotal").textContent = Number(s.users_total || 0);
  document.getElementById("healthUsersActive").textContent = l1T("systemHealth.activeUsers", { count: Number(s.users_active || 0) });
  document.getElementById("healthRlsCoverage").textContent = `${Number(s.security?.rls_coverage_percent || 0)}%`;
  document.getElementById("healthPoliciesCount").textContent = l1T("systemHealth.policies", { count: Number(s.security?.policies_count || 0) });

  document.getElementById("healthServicesList").innerHTML = [
    healthStatusItem(l1T("systemHealth.service.database"), s.database_online ? l1T("systemHealth.service.online") : l1T("systemHealth.service.offline"), s.database_online, `${s.latency_ms} ms`),
    healthStatusItem("backup-admin", l1T("systemHealth.service.configured"), true, l1T("systemHealth.service.backupDetail")),
    healthStatusItem("manage-user", l1T("systemHealth.service.configured"), true, l1T("systemHealth.service.userAdminDetail")),
    healthStatusItem(l1T("systemHealth.service.githubPages"), navigator.onLine ? l1T("systemHealth.service.online") : l1T("systemHealth.service.offline"), navigator.onLine, location.hostname)
  ].join("");

  document.getElementById("healthDatabaseMetrics").innerHTML = [
    [l1T("systemHealth.metric.tables"), s.tables_count], [l1T("systemHealth.metric.rows"), s.rows_total], [l1T("systemHealth.metric.dataSize"), formatBytes(s.database_size_bytes)], [l1T("systemHealth.metric.indexes"), s.indexes_count]
  ].map(([a,b]) => `<article><span>${a}</span><strong>${b}</strong></article>`).join("");

  document.getElementById("healthSecurityList").innerHTML = [
    healthStatusItem(l1T("systemHealth.security.rls"), `${s.security.rls_enabled_tables}/${s.security.public_tables}`, s.security.rls_coverage_percent === 100),
    healthStatusItem(l1T("systemHealth.security.databasePolicies"), s.security.policies_count, s.security.policies_count > 0),
    healthStatusItem(l1T("systemHealth.security.edgeAuth"), l1T("systemHealth.security.enabled"), true, l1T("systemHealth.security.jwtDetail")),
    healthStatusItem(l1T("systemHealth.security.superAdmin"), s.super_admins, s.super_admins > 0)
  ].join("");

  document.getElementById("healthVersionMetrics").innerHTML = [
    [l1T("systemHealth.version.system"), "PETATOE"], [l1T("systemHealth.version.version"), s.version || "1.0"], [l1T("systemHealth.version.environment"), l1T("systemHealth.version.production")], [l1T("systemHealth.version.serverTime"), l1DateTime(s.server_time)]
  ].map(([a,b]) => `<article><span>${a}</span><strong>${escapeHtml(String(b))}</strong></article>`).join("");

  document.getElementById("healthTablesBody").innerHTML = (s.tables || []).map(t => `<tr><td><strong>${escapeHtml(t.table_name)}</strong></td><td>${Number(t.row_count || 0)}</td><td>${formatBytes(t.total_bytes)}</td><td>${t.rls_enabled ? `<span class="record-status active">${escapeHtml(l1T("systemHealth.rls.enabled"))}</span>` : `<span class="record-status inactive">${escapeHtml(l1T("systemHealth.rls.disabled"))}</span>`}</td><td>${Number(t.policies_count || 0)}</td></tr>`).join("") || `<tr><td colspan="5" class="empty-state">${escapeHtml(l1T("systemHealth.empty.noData"))}</td></tr>`;

  document.getElementById("healthBackupsList").innerHTML = (s.recent_backups || []).map(b => healthStatusItem(
    b.operation_type === "restore" ? l1T("backups.operation.restore") : l1T("backups.operation.export"),
    b.status,
    b.status === "completed",
    l1T("systemHealth.backup.records", { count: b.total_records || 0, date: l1DateTime(b.created_at) })
  )).join("") || `<div class="empty-state">${escapeHtml(l1T("systemHealth.backup.empty"))}</div>`;

  document.getElementById("healthAlertsList").innerHTML = (s.alerts || []).map(a => healthStatusItem(
    a.title || l1T("systemHealth.alert.fallback"),
    a.severity || "warning",
    false,
    a.detail || ""
  )).join("") || healthStatusItem(l1T("systemHealth.alert.none"), l1T("systemHealth.status.healthy"), true, l1T("systemHealth.alert.last24h"));

  renderSyncRetentionObservability();
  renderSmartHealthInsights(healthEvaluation);
  renderPerformanceMonitor();
}

function healthAgeLabel(value) {
  const rt = (key, vars = {}) => l1T(`systemHealth.retention.${key}`, vars);
  if (!value) return rt("age.none");
  const stamp = Date.parse(String(value));
  if (!Number.isFinite(stamp)) return "—";
  const serverNow = Date.parse(String(syncRetentionObservabilitySnapshot?.serverTime || ""));
  const referenceNow = Number.isFinite(serverNow) ? serverNow : Date.now();
  const diff = Math.max(0, referenceNow - stamp);
  const minute = 60 * 1000;
  const hour = 60 * minute;
  const day = 24 * hour;
  if (diff < minute) return rt("age.now");
  if (diff < hour) return rt("age.minutes", { count: Math.max(1, Math.floor(diff / minute)) });
  if (diff < day) return rt("age.hours", { count: Math.max(1, Math.floor(diff / hour)) });
  const days = diff / day;
  return rt("age.days", { count: days < 10 ? days.toFixed(1) : Math.floor(days) });
}

function healthDateTimeLabel(value) {
  if (!value) return "—";
  const stamp = Date.parse(String(value));
  if (!Number.isFinite(stamp)) return "—";
  return new Date(stamp).toLocaleString(l1Locale());
}

function renderSyncRetentionObservability() {
  const content = document.getElementById("syncRetentionObservabilityContent");
  const status = document.getElementById("syncRetentionObservabilityStatus");
  const badge = document.getElementById("syncRetentionPruningBadge");
  if (!content || !status || !badge) return;

  const rt = (key, vars = {}) => l1T(`systemHealth.retention.${key}`, vars);

  if (currentRole() !== "super_admin") {
    badge.className = "record-status inactive";
    badge.textContent = rt("access.superAdminOnly");
    showDataStatus("syncRetentionObservabilityStatus", "");
    content.innerHTML = `<div class="empty-state">${escapeHtml(rt("access.superAdminDetail"))}</div>`;
    return;
  }

  if (syncRetentionObservabilityError) {
    badge.className = "record-status inactive";
    badge.textContent = rt("unavailable");
    showDataStatus("syncRetentionObservabilityStatus", syncRetentionObservabilityError, "error");
    content.innerHTML = `<div class="empty-state">${escapeHtml(rt("loadFailed"))}</div>`;
    return;
  }

  const snapshot = syncRetentionObservabilitySnapshot;
  if (!snapshot) {
    badge.className = "record-status inactive";
    badge.textContent = rt("waitingData");
    showDataStatus("syncRetentionObservabilityStatus", "");
    content.innerHTML = `<div class="empty-state">${escapeHtml(rt("noData"))}</div>`;
    return;
  }

  const queue = snapshot.queueDomains || {};
  const execution = queue.installationExecution || {};
  const seaVibe = queue.seaVibe || {};
  const crm = snapshot.crmRetention || {};
  const ledgers = snapshot.ledgers || {};
  const pruningDryRun = snapshot.ledgerPruningDryRun || {};
  const boundedPruningEngine = snapshot.boundedPruningEngine || {};
  const productionReadiness = snapshot.productionRetentionReadiness || {};
  const productionReadinessDomains = productionReadiness.domains || {};
  const pruningDryRunDomains = pruningDryRun.domains || {};
  const openOperations = Number(execution.openOperations || 0) + Number(seaVibe.openOperations || 0);
  const issueOperations = Number(execution.failed || 0) + Number(execution.conflict || 0) + Number(seaVibe.failed || 0) + Number(seaVibe.conflict || 0);
  const observationAge = healthAgeLabel(snapshot.observationStartedAt);
  const decisionGate = snapshot.decisionGate || {};
  const observationDays = Number(decisionGate.observationDays || 0);
  const requiredObservationDays = Number(decisionGate.requiredObservationDays || 60);
  const gateReady = decisionGate.status === "READY";

  const blockerKeys = {
    OBSERVATION_WINDOW_INCOMPLETE: "OBSERVATION_WINDOW_INCOMPLETE",
    QUEUE_REPLAY_HORIZON_UNBOUNDED: "QUEUE_REPLAY_HORIZON_UNBOUNDED",
    FINANCIAL_RETRY_HORIZON_UNBOUNDED: "FINANCIAL_RETRY_HORIZON_UNBOUNDED",
    OPEN_FAILED_OR_CONFLICT_OPERATIONS: "OPEN_FAILED_OR_CONFLICT_OPERATIONS",
    REPLAY_POLICY_DECISION_REQUIRED: "REPLAY_POLICY_DECISION_REQUIRED",
    REPLAY_POLICY_ROLLOUT_INCOMPLETE: "REPLAY_POLICY_ROLLOUT_INCOMPLETE",
    SERVER_REPLAY_ENFORCEMENT_PENDING: "SERVER_REPLAY_ENFORCEMENT_PENDING",
    SERVER_LEGACY_REPLAY_GRACE_ACTIVE: "SERVER_LEGACY_REPLAY_GRACE_ACTIVE",
    FINANCIAL_RETRY_POLICY_REQUIRED: "FINANCIAL_RETRY_POLICY_REQUIRED",
    FINANCIAL_REPLAY_HORIZON_EXPIRED: "FINANCIAL_REPLAY_HORIZON_EXPIRED",
    LEDGER_PRUNING_REMAINS_DISABLED: "LEDGER_PRUNING_REMAINS_DISABLED",
    DECISION_GATE_NOT_READY: "DECISION_GATE_NOT_READY",
    LEDGER_PRUNING_DISABLED: "LEDGER_PRUNING_DISABLED",
    UNPROTECTED_LEDGER_ROWS: "UNPROTECTED_LEDGER_ROWS",
    REPLAY_GUARD_POLICY_MISMATCH: "REPLAY_GUARD_POLICY_MISMATCH",
    REPLAY_GUARD_CONTENT_MISMATCH: "REPLAY_GUARD_CONTENT_MISMATCH",
    ACTIVE_CLIENT_REPLAY_POLICY_ROLLOUT_INCOMPLETE: "ACTIVE_CLIENT_REPLAY_POLICY_ROLLOUT_INCOMPLETE",
    EXECUTION_REPLAY_GUARD_COVERAGE_INCOMPLETE: "EXECUTION_REPLAY_GUARD_COVERAGE_INCOMPLETE",
    SEA_VIBE_REPLAY_GUARD_COVERAGE_INCOMPLETE: "SEA_VIBE_REPLAY_GUARD_COVERAGE_INCOMPLETE",
    FINANCIAL_REPLAY_GUARD_COVERAGE_INCOMPLETE: "FINANCIAL_REPLAY_GUARD_COVERAGE_INCOMPLETE",
    SERVER_REPLAY_POLICY_MISSING: "SERVER_REPLAY_POLICY_MISSING",
    FINANCIAL_REPLAY_POLICY_MISSING: "FINANCIAL_REPLAY_POLICY_MISSING"
  };
  const labelBlocker = code => {
    const normalized = String(code || "");
    return blockerKeys[normalized] ? rt(`blocker.${blockerKeys[normalized]}`) : (normalized || rt("unspecified"));
  };
  const readinessKeys = {
    DEFINE_MAX_REPLAY_AGE_POLICY: "DEFINE_MAX_REPLAY_AGE_POLICY",
    ENFORCE_REPLAY_POLICY_SERVER_SIDE: "ENFORCE_REPLAY_POLICY_SERVER_SIDE",
    WAIT_SERVER_LEGACY_REPLAY_GRACE: "WAIT_SERVER_LEGACY_REPLAY_GRACE",
    DEFINE_FINANCIAL_RETRY_POLICY: "DEFINE_FINANCIAL_RETRY_POLICY",
    WAIT_RETENTION_GATE_REQUIREMENTS: "WAIT_RETENTION_GATE_REQUIREMENTS",
    WAIT_OBSERVATION_WINDOW: "WAIT_OBSERVATION_WINDOW",
    WAIT_ACTIVE_CLIENT_ROLLOUT: "WAIT_ACTIVE_CLIENT_ROLLOUT",
    BOUNDED_PRUNING_IMPLEMENTATION_PENDING: "BOUNDED_PRUNING_IMPLEMENTATION_PENDING",
    RETENTION_PRUNING_IMPLEMENTATION_PENDING: "RETENTION_PRUNING_IMPLEMENTATION_PENDING",
    REPLAY_GUARD_COVERAGE_INCOMPLETE: "REPLAY_GUARD_COVERAGE_INCOMPLETE",
    REPLAY_POLICY_SERVER_CONTRACT_INCOMPLETE: "REPLAY_POLICY_SERVER_CONTRACT_INCOMPLETE",
    PRUNING_ACTIVATION_MIGRATION_REQUIRED: "PRUNING_ACTIVATION_MIGRATION_REQUIRED"
  };
  const readinessCode = String(decisionGate.nextDecisionRequired || "");
  const readinessText = gateReady
    ? rt("readiness.passedGate")
    : (readinessKeys[readinessCode] ? rt(`readiness.${readinessKeys[readinessCode]}`) : String(snapshot.readinessReason || rt("unspecified")));

  badge.className = `record-status ${gateReady ? "active" : "inactive"}`;
  badge.textContent = gateReady ? "Decision Gate READY" : "Decision Gate HOLD";
  showDataStatus("syncRetentionObservabilityStatus", "");

  const queueRows = [
    [rt("domain.executionAppointments"), execution],
    [rt("domain.seaVibe"), seaVibe]
  ].map(([label, item]) => `
    <tr>
      <td><strong>${escapeHtml(label)}</strong></td>
      <td>${Number(item.activeClients || 0)}</td>
      <td>${Number(item.openOperations || 0)}</td>
      <td>${Number(item.pending || 0)} / ${Number(item.retry || 0)}</td>
      <td>${Number(item.failed || 0)} / ${Number(item.conflict || 0)}</td>
      <td>${Number(item.expiredFailedOrConflict || 0)} / ${Number(item.replayableFailedOrConflict || 0)}</td>
      <td>${item.replayPolicyObserved ? escapeHtml(rt("queue.policyDays", { count: Number(item.replayHorizonDays || 90) })) : escapeHtml(rt("rollout.waiting"))}</td>
      <td>${escapeHtml(healthAgeLabel(item.oldestOpenAt))}</td>
      <td>${escapeHtml(healthDateTimeLabel(item.lastSeenAt))}</td>
    </tr>`).join("");

  const ledgerRows = [
    ["Execution", ledgers.installationExecution || {}],
    ["Financial", ledgers.installationFinancial || {}],
    ["SEA VIBE", ledgers.seaVibe || {}]
  ].map(([label, item]) => `
    <tr>
      <td><strong>${escapeHtml(label)}</strong></td>
      <td>${Number(item.rows || 0)}</td>
      <td>${escapeHtml(healthAgeLabel(item.oldestAt))}</td>
      <td>${escapeHtml(item.queueBacked ? rt("retry.queueBacked") : rt("retry.online"))}</td>
      <td><span class="record-status inactive">${escapeHtml(rt("retention.protected"))}</span></td>
    </tr>`).join("");

  const pruningDryRunRows = [
    ["Execution", pruningDryRunDomains.installationExecution || {}],
    ["Financial", pruningDryRunDomains.installationFinancial || {}],
    ["SEA VIBE", pruningDryRunDomains.seaVibe || {}]
  ].map(([label, item]) => {
    const blockers = Array.isArray(item.blockers) ? item.blockers : [];
    const coverage = Number(item.totalRows || 0) > 0
      ? `${Math.round((Number(item.guardedRows || 0) / Number(item.totalRows || 1)) * 100)}%`
      : "100%";
    const retentionDays = Number(item.candidateRetentionDays || 0);
    return `
      <tr>
        <td><strong>${escapeHtml(label)}</strong></td>
        <td>${Number(item.totalRows || 0)}</td>
        <td>${Number(item.guardedRows || 0)} (${coverage})</td>
        <td>${Number(item.unprotectedRows || 0)}</td>
        <td>${Number(item.technicalCandidateRows || 0)}</td>
        <td>${escapeHtml(healthAgeLabel(item.oldestCandidateAt))}</td>
        <td>${retentionDays ? escapeHtml(rt("pruning.retentionDays", { count: retentionDays })) : "—"}</td>
        <td><span class="record-status inactive">${escapeHtml(rt("dryRun.only"))}</span></td>
        <td>${escapeHtml(blockers.map(labelBlocker).join("، ") || rt("dryRun.noGuardGap"))}</td>
      </tr>`;
  }).join("");

  const pruningDryRunBlockers = Array.isArray(pruningDryRun.blockers) ? pruningDryRun.blockers : [];
  const gateDomains = decisionGate.domains || {};
  const gateRows = [
    [rt("domain.executionAppointments"), gateDomains.installationExecution || {}],
    [rt("domain.seaVibe"), gateDomains.seaVibe || {}],
    [rt("domain.financial"), gateDomains.installationFinancial || {}]
  ].map(([label, item]) => {
    const blockers = Array.isArray(item.blockers) ? item.blockers : [];
    const state = item.status === "READY" ? "active" : "inactive";
    const oldest = item.queueBacked ? healthAgeLabel(item.oldestOpenAt) : "—";
    return `
      <tr>
        <td><strong>${escapeHtml(label)}</strong></td>
        <td><span class="record-status ${state}">${escapeHtml(item.status || "HOLD")}</span></td>
        <td>${item.replayHorizonBounded ? escapeHtml(rt("days", { count: Number(item.replayHorizonDays || decisionGate.queueReplayHorizonDays || 90) })) : escapeHtml(rt("unspecified"))}</td>
        <td>${item.queueBacked ? Number(item.openOperations || 0) : "—"}</td>
        <td>${item.queueBacked ? Number(item.failedOrConflict || 0) : "—"}</td>
        <td>${escapeHtml(oldest)}</td>
        <td>${escapeHtml(blockers.map(labelBlocker).join("، ") || rt("noBlockers"))}</td>
      </tr>`;
  }).join("");

  const rolloutRows = [
    ["Execution", productionReadinessDomains.installationExecution || {}],
    ["SEA VIBE", productionReadinessDomains.seaVibe || {}],
    ["Financial", productionReadinessDomains.installationFinancial || {}]
  ].map(([label, item]) => {
    const blockers = Array.isArray(item.blockers) ? item.blockers : [];
    const activeClients = item.activeClients == null ? "—" : Number(item.activeClients || 0);
    const policyClients = item.activePolicyClients == null ? "—" : Number(item.activePolicyClients || 0);
    const legacyClients = item.legacyOrUnboundedActiveClients == null ? "—" : Number(item.legacyOrUnboundedActiveClients || 0);
    const rollout = item.rolloutCoveragePercent == null ? rt("rollout.serverOnly") : `${Number(item.rolloutCoveragePercent || 0)}%`;
    return `
      <tr>
        <td><strong>${escapeHtml(label)}</strong></td>
        <td><span class="record-status ${item.status === "READY" ? "active" : "inactive"}">${escapeHtml(item.status || "HOLD")}</span></td>
        <td>${activeClients}</td>
        <td>${policyClients}</td>
        <td>${legacyClients}</td>
        <td>${escapeHtml(rollout)}</td>
        <td>${item.guardCoverageSatisfied ? escapeHtml(rt("rollout.guardComplete")) : escapeHtml(rt("rollout.incomplete"))}</td>
        <td>${escapeHtml(healthDateTimeLabel(item.allCurrentRowsSafetyMaturityAt))}</td>
        <td>${escapeHtml(blockers.map(labelBlocker).join("، ") || rt("noBlockers"))}</td>
      </tr>`;
  }).join("");

  const overallBlockers = Array.isArray(decisionGate.blockers) ? decisionGate.blockers : [];
  const crmEntities = crm.entities || {};
  const crmRows = [
    [rt("domain.customers"), crmEntities.customers || {}],
    [rt("domain.followups"), crmEntities.followups || {}],
    [rt("domain.contracts"), crmEntities.quotations || {}]
  ].map(([label, item]) => `
    <tr>
      <td><strong>${escapeHtml(label)}</strong></td>
      <td>${Number(item.activeClients || 0)}</td>
      <td>${Number(item.watermarkRows || 0)}</td>
      <td>${escapeHtml(healthAgeLabel(item.oldestCursorAt))}</td>
      <td>${escapeHtml(healthAgeLabel(item.oldestFullSyncAt))}</td>
      <td>${escapeHtml(healthDateTimeLabel(item.lastSeenAt))}</td>
    </tr>`).join("");

  const queueCandidate = Number(decisionGate.candidateRetentionDays || 0) || "—";
  const financialCandidate = Number(decisionGate.financialCandidateRetentionDays || 0) || "—";

  content.innerHTML = `
    <div class="diagnostics-summary-grid">
      <article><span>${escapeHtml(rt("summary.observationWindow"))}</span><strong>${escapeHtml(observationAge)}</strong><small>${escapeHtml(rt("summary.minimumDecisionDays", { current: observationDays, required: requiredObservationDays }))}</small></article>
      <article><span>${escapeHtml(rt("summary.queueOpen"))}</span><strong>${openOperations}</strong><small>${escapeHtml(rt("summary.executionSeaVibe"))}</small></article>
      <article><span>${escapeHtml(rt("summary.failConflict"))}</span><strong>${issueOperations}</strong><small>${escapeHtml(rt("summary.needsAttention"))}</small></article>
      <article><span>${escapeHtml(rt("summary.crmTombstones"))}</span><strong>${Number(crm.tombstones || 0)}</strong><small>${escapeHtml(rt("summary.oldest", { value: healthAgeLabel(crm.oldestTombstoneAt) }))}</small></article>
      <article><span>${escapeHtml(rt("summary.decisionGate"))}</span><strong>${gateReady ? "READY" : "HOLD"}</strong><small>${escapeHtml(readinessText)}</small></article>
    </div>

    <div class="panel-header"><div><h3>${escapeHtml(rt("decision.title"))}</h3><p>${escapeHtml(rt("decision.note"))}</p></div></div>
    <div class="health-metrics-grid">
      <article><span>${escapeHtml(rt("decision.observationWindow"))}</span><strong>${escapeHtml(decisionGate.observationWindowSatisfied ? rt("decision.complete") : rt("decision.incomplete"))}</strong><small>${escapeHtml(rt("rollout.observationDays", { current: observationDays, required: requiredObservationDays }))}</small></article>
      <article><span>${escapeHtml(rt("decision.queueReplayHorizon"))}</span><strong>${escapeHtml(decisionGate.queueReplayHorizonBounded ? rt("days", { count: Number(decisionGate.queueReplayHorizonDays || 90) }) : rt("unspecified"))}</strong><small>${escapeHtml(rt("decision.queuePolicyNote"))}</small></article>
      <article><span>${escapeHtml(rt("decision.financialRetryHorizon"))}</span><strong>${escapeHtml(decisionGate.financialRetryHorizonBounded ? rt("days", { count: Number(decisionGate.financialRetryHorizonDays || 90) }) : rt("unspecified"))}</strong><small>${escapeHtml(decisionGate.financialServerReplayEnforcementEnabled ? rt("decision.serverEnforced") : rt("decision.onlineRetries"))}</small></article>
      <article><span>${escapeHtml(rt("decision.oldestReplay"))}</span><strong>${escapeHtml(healthAgeLabel(decisionGate.observedOldestOpenOperationAt))}</strong><small>${escapeHtml(rt("decision.evidenceOnly"))}</small></article>
      <article><span>${escapeHtml(rt("decision.candidateRetention"))}</span><strong>${decisionGate.candidateRetentionDays ? escapeHtml(rt("days", { count: Number(decisionGate.candidateRetentionDays) })) : escapeHtml(rt("unspecified"))}</strong><small>${escapeHtml(rt("decision.candidateDetail", { queue: queueCandidate, financial: financialCandidate }))}</small></article>
    </div>
    <div class="data-status info">${escapeHtml(overallBlockers.map(labelBlocker).join(" — ") || rt("decision.noCurrentBlockers"))}</div>
    <div class="table-wrap"><table>
      <thead><tr><th>${escapeHtml(rt("table.domain"))}</th><th>${escapeHtml(rt("table.decision"))}</th><th>${escapeHtml(rt("table.replayHorizon"))}</th><th>${escapeHtml(rt("table.open"))}</th><th>${escapeHtml(rt("table.failedConflict"))}</th><th>${escapeHtml(rt("table.oldestOperation"))}</th><th>${escapeHtml(rt("table.blockers"))}</th></tr></thead>
      <tbody>${gateRows}</tbody>
    </table></div>

    <div class="panel-header"><div><h3>${escapeHtml(rt("rollout.title"))}</h3><p>${escapeHtml(rt("rollout.note"))}</p></div></div>
    <div class="health-metrics-grid">
      <article><span>${escapeHtml(rt("rollout.productionGate"))}</span><strong>${escapeHtml(productionReadiness.status || "HOLD")}</strong><small>${escapeHtml(gateReady ? rt("rollout.passed") : rt("rollout.monitoring"))}</small></article>
      <article><span>${escapeHtml(rt("rollout.observationReadyAt"))}</span><strong>${escapeHtml(healthDateTimeLabel(productionReadiness.observationReadyAt))}</strong><small>${escapeHtml(rt("rollout.observationDays", { current: Number(productionReadiness.observationDays || 0), required: Number(productionReadiness.requiredObservationDays || 60) }))}</small></article>
      <article><span>${escapeHtml(rt("rollout.legacyGraceEnds"))}</span><strong>${escapeHtml(healthDateTimeLabel(productionReadiness.legacyV1AcceptUntil))}</strong><small>${escapeHtml(productionReadiness.legacyV1GraceActive ? rt("rollout.graceActive") : rt("rollout.graceEnded"))}</small></article>
      <article><span>${escapeHtml(rt("rollout.timeGate"))}</span><strong>${escapeHtml(healthDateTimeLabel(productionReadiness.timeConditionsReadyAt))}</strong><small>${escapeHtml(rt("rollout.timeGateNote"))}</small></article>
      <article><span>${escapeHtml(rt("rollout.pruningEngine"))}</span><strong>${escapeHtml(boundedPruningEngine.engineInstalled ? rt("rollout.engineInstalled") : rt("rollout.engineNotInstalled"))}</strong><small>${escapeHtml(rt("rollout.batchCap", { count: Number(boundedPruningEngine.maxBatchRows || 100) }))}</small></article>
      <article><span>${escapeHtml(rt("rollout.pruningSwitch"))}</span><strong>${escapeHtml(boundedPruningEngine.executionEnabled ? rt("rollout.switchOn") : rt("rollout.switchOff"))}</strong><small>${escapeHtml(boundedPruningEngine.authenticatedExecuteGranted ? rt("rollout.executeGrant") : rt("rollout.noExecuteGrant"))}</small></article>
    </div>
    <div class="table-wrap"><table>
      <thead><tr><th>${escapeHtml(rt("rollout.col.domain"))}</th><th>${escapeHtml(rt("rollout.col.gate"))}</th><th>${escapeHtml(rt("rollout.col.activeClients"))}</th><th>${escapeHtml(rt("rollout.col.policyClients"))}</th><th>${escapeHtml(rt("rollout.col.legacy"))}</th><th>${escapeHtml(rt("rollout.col.rollout"))}</th><th>${escapeHtml(rt("rollout.col.guardCoverage"))}</th><th>${escapeHtml(rt("rollout.col.safeAfter"))}</th><th>${escapeHtml(rt("rollout.col.blockers"))}</th></tr></thead>
      <tbody>${rolloutRows}</tbody>
    </table></div>

    <div class="panel-header"><div><h3>${escapeHtml(rt("queue.title"))}</h3><p>${escapeHtml(rt("queue.note"))}</p></div></div>
    <div class="table-wrap"><table>
      <thead><tr><th>${escapeHtml(rt("queue.col.domain"))}</th><th>${escapeHtml(rt("queue.col.activeClients"))}</th><th>${escapeHtml(rt("queue.col.open"))}</th><th>${escapeHtml(rt("queue.col.pendingRetry"))}</th><th>${escapeHtml(rt("queue.col.failedConflict"))}</th><th>${escapeHtml(rt("queue.col.expiredReplayable"))}</th><th>${escapeHtml(rt("queue.col.policy"))}</th><th>${escapeHtml(rt("queue.col.oldest"))}</th><th>${escapeHtml(rt("queue.col.lastSeen"))}</th></tr></thead>
      <tbody>${queueRows}</tbody>
    </table></div>

    <div class="panel-header"><div><h3>${escapeHtml(rt("ledgers.title"))}</h3><p>${escapeHtml(rt("ledgers.note"))}</p></div></div>
    <div class="table-wrap"><table>
      <thead><tr><th>${escapeHtml(rt("ledgers.col.ledger"))}</th><th>${escapeHtml(rt("ledgers.col.rows"))}</th><th>${escapeHtml(rt("ledgers.col.oldestAge"))}</th><th>${escapeHtml(rt("ledgers.col.retrySource"))}</th><th>${escapeHtml(rt("ledgers.col.retention"))}</th></tr></thead>
      <tbody>${ledgerRows}</tbody>
    </table></div>

    <div class="panel-header"><div><h3>${escapeHtml(rt("dryRun.title"))}</h3><p>${escapeHtml(rt("dryRun.note"))}</p></div></div>
    <div class="health-metrics-grid">
      <article><span>${escapeHtml(rt("dryRun.technicalCandidates"))}</span><strong>${Number(pruningDryRun.technicalCandidateRows || 0)}</strong><small>${escapeHtml(rt("dryRun.technicalNote"))}</small></article>
      <article><span>${escapeHtml(rt("dryRun.unprotectedRows"))}</span><strong>${Number(pruningDryRun.unprotectedRows || 0)}</strong><small>${escapeHtml(rt("dryRun.unprotectedNote"))}</small></article>
      <article><span>${escapeHtml(rt("dryRun.allowedNow"))}</span><strong>NO</strong><small>${escapeHtml(pruningDryRun.decisionGateStatus === "READY" ? rt("dryRun.switchDisabled") : rt("dryRun.gateHold"))}</small></article>
      <article><span>${escapeHtml(rt("dryRun.executionMode"))}</span><strong>DRY-RUN</strong><small>${escapeHtml(rt("dryRun.deleteExecuted", { value: pruningDryRun.deleteExecuted === true ? "true" : "false" }))}</small></article>
    </div>
    <div class="data-status info">${escapeHtml(pruningDryRunBlockers.map(labelBlocker).join(" — ") || rt("dryRun.noGaps"))}</div>
    <div class="table-wrap"><table>
      <thead><tr><th>${escapeHtml(rt("dryRun.col.ledger"))}</th><th>${escapeHtml(rt("dryRun.col.rows"))}</th><th>${escapeHtml(rt("dryRun.col.guarded"))}</th><th>${escapeHtml(rt("dryRun.col.unprotected"))}</th><th>${escapeHtml(rt("dryRun.col.candidates"))}</th><th>${escapeHtml(rt("dryRun.col.oldest"))}</th><th>${escapeHtml(rt("dryRun.col.retention"))}</th><th>${escapeHtml(rt("dryRun.col.deleteNow"))}</th><th>${escapeHtml(rt("dryRun.col.guardNotes"))}</th></tr></thead>
      <tbody>${pruningDryRunRows}</tbody>
    </table></div>

    <div class="health-metrics-grid">
      <article><span>${escapeHtml(rt("crm.activeClients"))}</span><strong>${Number(crm.activeClients || 0)}</strong></article>
      <article><span>${escapeHtml(rt("crm.watermarks"))}</span><strong>${Number(crm.activeWatermarkRows || 0)}</strong></article>
      <article><span>${escapeHtml(rt("crm.oldTombstones"))}</span><strong>${Number(crm.olderThanMinimumRetention || 0)}</strong></article>
      <article><span>${escapeHtml(rt("crm.nextMaintenance"))}</span><strong>${Number(crm.eligibleForNextMaintenance || 0)}</strong></article>
      <article><span>${escapeHtml(rt("crm.blockedClients"))}</span><strong>${Number(crm.blockedByActiveClients || 0)}</strong></article>
      <article><span>${escapeHtml(rt("crm.minimumRetention"))}</span><strong>${escapeHtml(rt("crm.minimumRetentionDays", { count: Number(snapshot.retentionPolicy?.crmTombstoneMinimumDays || 60) }))}</strong></article>
    </div>

    <div class="panel-header"><div><h3>${escapeHtml(rt("crm.title"))}</h3><p>${escapeHtml(rt("crm.note"))}</p></div></div>
    <div class="table-wrap"><table>
      <thead><tr><th>${escapeHtml(rt("crm.col.entity"))}</th><th>${escapeHtml(rt("crm.col.activeClients"))}</th><th>${escapeHtml(rt("crm.col.watermarks"))}</th><th>${escapeHtml(rt("crm.col.oldestCursor"))}</th><th>${escapeHtml(rt("crm.col.oldestFullSync"))}</th><th>${escapeHtml(rt("crm.col.lastSeen"))}</th></tr></thead>
      <tbody>${crmRows}</tbody>
    </table></div>`;
}

function reportCurrency(value) {
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "SAR",
    currencyDisplay: "code",
    maximumFractionDigits: 0
  }).format(Number(value || 0));
}

function reportFilterValues() {
  return {
    from: document.getElementById("reportsDateFrom")?.value || "",
    to: document.getElementById("reportsDateTo")?.value || "",
    representative: document.getElementById("reportsRepresentativeFilter")?.value || "",
    target: Number(document.getElementById("reportsSalesTarget")?.value || 0)
  };
}

function populateReportsRepresentativeFilter() {
  const select = document.getElementById("reportsRepresentativeFilter");
  if (!select) return;

  const selected = select.value;
  const names = [...new Set([
    ...customers.map(item => item.representative),
    ...followups.map(item => item.representative),
    ...quotations.map(item => item.representative)
  ].filter(Boolean))].sort((a, b) => a.localeCompare(b, "ar"));

  replaceSelectOptions(
    select,
    names.map(name => ({ label: name, value: name })),
    l1T("reportsOverview.filter.allRepresentatives"),
    selected
  );
}

async function ensureReportsData() {
  showDataStatus("reportsStatus", l1T("reportsOverview.loading"), "info");
  try {
    await Promise.all([
      loadReferenceDataFromSupabase(),
      loadCustomersFromSupabase(),
      loadFollowupsFromSupabase(),
      loadQuotationsFromSupabase()
    ]);
    populateReportsRepresentativeFilter();
    showDataStatus("reportsStatus", "");
  } catch (error) {
    showDataStatus(
      "reportsStatus",
      error instanceof Error ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message) : l1T("reportsOverview.error.load"),
      "error"
    );
  }
}

function analyticsLabel(type, key) {
  if (type === "activity") {
    const labels = {
      active_7_days: "reportsOverview.activity.active7",
      active_30_days: "reportsOverview.activity.active30",
      inactive_30_days: "reportsOverview.activity.inactive30",
      never_contacted: "reportsOverview.activity.neverContacted"
    };
    return labels[key] ? l1T(labels[key]) : key;
  }
  if (key === "غير محدد") return l1T("reportsOverview.common.unspecified");
  return key;
}

function reportsMonthLabel(monthKey) {
  const [year, month] = String(monthKey || "").split("-").map(Number);
  if (!year || !month) return String(monthKey || "—");
  return new Date(year, month - 1, 1).toLocaleDateString(l1Locale(), { month: "short", year: "2-digit" });
}

function reportsFollowupReasonLabel(reason) {
  const map = {
    "متابعة متأخرة": "reportsOverview.followupReason.overdue",
    "بدون متابعة": "reportsOverview.followupReason.none"
  };
  return map[reason] ? l1T(map[reason]) : String(reason || "");
}

function renderAnalyticsBars(containerId, entries, options = {}) {
  const container = document.getElementById(containerId);
  if (!container) return;

  const rows = Object.entries(entries || {})
    .sort((a, b) => b[1] - a[1])
    .slice(0, options.limit || 10);

  const max = Math.max(1, ...rows.map(([, value]) => Number(value || 0)));

  container.innerHTML = rows.length
    ? rows.map(([label, value], index) => `
      <div class="analytics-bar-row">
        <div>
          <span>${index + 1}</span>
          <strong>${escapeHtml(options.labeler ? options.labeler(label) : label)}</strong>
        </div>
        <div class="analytics-bar-track">
          <span style="width:${Number(value || 0) / max * 100}%"></span>
        </div>
        <b>${Number(value || 0)}</b>
      </div>
    `).join("")
    : `<div class="empty-state">${escapeHtml(l1T("reportsOverview.empty.range"))}</div>`;
}

function renderCustomerAnalytics(report) {
  renderAnalyticsBars(
    "customerAnalyticsBreakdown",
    report.customerAnalytics?.[activeCustomerAnalyticsTab] || {},
    {
      labeler: label => analyticsLabel(activeCustomerAnalyticsTab, label)
    }
  );
}

function reportStatusColorClass(status) {
  if (status === "مقبول") return "accepted";
  if (status === "مرفوض" || status === "ملغي") return "rejected";
  return "pending";
}

function reportPeriodLabel(from, to) {
  if (!from || !to) return l1T("reportsOverview.period.all");
  return `${formatDate(from)} — ${formatDate(to)}`;
}

function renderReportDelta(id, value) {
  const element = document.getElementById(id);
  if (!element) return;

  const numeric = Number(value || 0);
  const direction = numeric > 0 ? "positive" : numeric < 0 ? "negative" : "neutral";
  element.className = `kpi-delta ${direction}`;
  element.textContent = `${numeric > 0 ? "+" : ""}${numeric.toFixed(1)}%`;
}

function saveReportsTarget() {
  const value = Number(document.getElementById("reportsSalesTarget")?.value || 0);
  localStorage.setItem("kyum_reports_sales_target", String(Math.max(0, value)));
}

function renderReportsOverview() {
  if (!window.ReportsEngine) return;

  const report = window.ReportsEngine.build(
    { customers, followups, quotations },
    reportFilterValues()
  );
  currentReportsSnapshot = report;

  const setText = (id, value) => {
    const element = document.getElementById(id);
    if (element) element.textContent = value;
  };
  const tf = (key, vars = {}) => l1T(key, vars);

  setText("executiveCurrentPeriod", reportPeriodLabel(report.filters.from, report.filters.to));
  setText("executivePreviousPeriod", reportPeriodLabel(report.previousFilters.from, report.previousFilters.to));
  setText("executiveTargetAchievement", `${report.totals.targetAchievement.toFixed(1)}%`);

  setText("reportCustomersTotal", report.totals.customers);
  setText("reportCustomersNew", tf("reportsOverview.format.new", { count: report.totals.newCustomers }));
  setText("reportTodayFollowups", report.totals.todayFollowups);
  setText("reportFollowupsTotal", report.totals.followups);
  setText("reportFollowupsOverdue", tf("reportsOverview.format.overdue", { count: report.totals.overdueFollowups }));
  setText("reportCompletedFollowups", tf("reportsOverview.format.completed", { count: report.totals.completedFollowups }));
  setText("reportQuotationsTotal", report.totals.quotations);
  setText("reportQuotationsAccepted", tf("reportsOverview.format.accepted", { count: report.totals.acceptedQuotations }));
  setText("reportQuotationsValue", reportCurrency(report.totals.quotationValue));
  setText("reportAcceptedValue", tf("reportsOverview.format.acceptedValue", { value: reportCurrency(report.totals.acceptedValue) }));
  setText("reportConversionRate", `${report.totals.conversionRate.toFixed(1)}%`);
  setText("reportTargetAchievement", `${report.totals.targetAchievement.toFixed(1)}%`);
  setText("reportTargetRemaining", tf("reportsOverview.format.remaining", { value: reportCurrency(report.totals.targetRemaining) }));
  setText("reportCustomersWithoutFollowup", report.totals.customersWithoutFollowup);

  renderReportDelta("reportCustomersDelta", report.deltas.customers);
  renderReportDelta("reportTodayFollowupsDelta", report.deltas.todayFollowups);
  renderReportDelta("reportFollowupsDelta", report.deltas.followups);
  renderReportDelta("reportQuotationsDelta", report.deltas.quotations);
  renderReportDelta("reportQuotationValueDelta", report.deltas.quotationValue);
  renderReportDelta("reportConversionDelta", report.deltas.conversionRate);
  renderReportDelta("reportTargetDelta", report.deltas.targetAchievement);
  renderReportDelta("reportWithoutFollowupDelta", report.deltas.customersWithoutFollowup);

  const funnelStageKeys = {
    lead: "reportsOverview.funnel.stage.lead",
    qualified: "reportsOverview.funnel.stage.qualified",
    followup: "reportsOverview.funnel.stage.followup",
    quotation: "reportsOverview.funnel.stage.quotation",
    negotiation: "reportsOverview.funnel.stage.negotiation",
    won: "reportsOverview.funnel.stage.won"
  };
  const maxFunnel = Math.max(1, ...report.funnel.map(item => item.value));
  document.getElementById("reportsFunnel").innerHTML = report.funnel.map((item, index) => `
    <div class="executive-funnel-stage stage-${item.key}">
      <div class="executive-funnel-stage-head">
        <span>${index + 1}</span>
        <div>
          <strong>${escapeHtml(item.label)}</strong>
          <small>${escapeHtml(tf(funnelStageKeys[item.key] || "reportsOverview.common.unspecified"))}</small>
        </div>
        <b>${item.value}</b>
      </div>
      <div class="executive-funnel-bar">
        <span style="width:${Math.max(3, item.value / maxFunnel * 100)}%"></span>
      </div>
      <div class="executive-funnel-rates">
        <small>${escapeHtml(tf("reportsOverview.funnel.fromPrevious", { value: item.stageConversion.toFixed(1) }))}</small>
        <small>${escapeHtml(tf("reportsOverview.funnel.fromTotal", { value: item.totalConversion.toFixed(1) }))}</small>
      </div>
    </div>
  `).join("");

  const won = report.funnel.find(item => item.key === "won");
  const lead = report.funnel.find(item => item.key === "lead");
  const negotiation = report.funnel.find(item => item.key === "negotiation");
  document.getElementById("executiveFunnelSummary").innerHTML = `
    <article><span>Lead → Won</span><strong>${lead?.value ? (won.value / lead.value * 100).toFixed(1) : "0.0"}%</strong></article>
    <article><span>${escapeHtml(tf("reportsOverview.funnel.negotiating"))}</span><strong>${negotiation?.value || 0}</strong></article>
    <article><span>${escapeHtml(tf("reportsOverview.funnel.wonDeals"))}</span><strong>${won?.value || 0}</strong></article>
  `;

  const statusEntries = Object.entries(report.quotationStatuses).sort((a, b) => b[1] - a[1]);
  const maxStatus = Math.max(1, ...statusEntries.map(([, value]) => value));
  document.getElementById("quotationStatusBreakdown").innerHTML = statusEntries.length
    ? statusEntries.map(([status, value]) => `
      <div class="report-status-row">
        <div><span class="report-status-dot ${reportStatusColorClass(status)}"></span><strong>${escapeHtml(status === "غير محدد" ? tf("reportsOverview.common.unspecified") : quotationStatusLabel(status))}</strong></div>
        <div class="report-status-track"><span class="${reportStatusColorClass(status)}" style="width:${value / maxStatus * 100}%"></span></div>
        <b>${value}</b>
      </div>`).join("")
    : `<div class="empty-state">${escapeHtml(tf("reportsOverview.empty.contractsRange"))}</div>`;

  const maxMonthValue = Math.max(1, ...report.months.flatMap(item => [item.customers, item.followups, item.quotations]));
  document.getElementById("reportsMonthlyTrend").innerHTML = report.months.map(item => `
    <div class="monthly-column">
      <div class="monthly-bars">
        <span class="customers" style="height:${item.customers / maxMonthValue * 100}%" title="${escapeHtml(tf("reportsOverview.chart.customers", { count: item.customers }))}"></span>
        <span class="followups" style="height:${item.followups / maxMonthValue * 100}%" title="${escapeHtml(tf("reportsOverview.chart.followups", { count: item.followups }))}"></span>
        <span class="quotations" style="height:${item.quotations / maxMonthValue * 100}%" title="${escapeHtml(tf("reportsOverview.chart.contracts", { count: item.quotations }))}"></span>
      </div>
      <small>${escapeHtml(reportsMonthLabel(item.key))}</small>
    </div>`).join("");

  const followupItems = [
    [tf("followups.status.overdue"), report.followupStates.overdue || 0, "critical"],
    [tf("followups.status.today"), report.followupStates.today || 0, "warning"],
    [tf("followups.status.upcoming"), report.followupStates.upcoming || 0, "info"],
    [tf("followups.status.completed"), report.followupStates.completed || 0, "healthy"],
    [tf("reportsOverview.followup.noDate"), report.followupStates.no_date || 0, "muted"]
  ];
  document.getElementById("followupReportSummary").innerHTML = followupItems.map(([label, value, type]) => `<article class="${type}"><span>${escapeHtml(label)}</span><strong>${value}</strong></article>`).join("");

  renderCustomerAnalytics(report);
  setText("quotationAverageValue", reportCurrency(report.quotationAnalytics.averageValue));
  setText("quotationHighestValue", reportCurrency(report.quotationAnalytics.highestValue));
  setText("quotationLowestValue", reportCurrency(report.quotationAnalytics.lowestValue));
  setText("quotationOpenValue", reportCurrency(report.quotationAnalytics.openValue));
  setText("quotationRejectedValue", reportCurrency(report.quotationAnalytics.rejectedValue));
  setText("quotationRejectionRate", `${report.quotationAnalytics.rejectionRate.toFixed(1)}%`);
  renderAnalyticsBars("lossReasonsAnalytics", report.lossReasons, { limit: 10, labeler: label => label === "غير محدد" ? tf("reportsOverview.common.unspecified") : label });

  const topCustomers = document.getElementById("topCustomersByValue");
  topCustomers.innerHTML = report.topCustomersByValue.length
    ? report.topCustomersByValue.map((item, index) => `<article class="top-customer-item"><span>${index + 1}</span><div><strong>${escapeHtml(item.name)}</strong><small>${escapeHtml(tf("reportsOverview.format.contractsAccepted", { contracts: item.quotations, accepted: item.accepted }))}</small></div><b>${reportCurrency(item.totalValue)}</b></article>`).join("")
    : `<div class="empty-state">${escapeHtml(tf("reportsOverview.empty.contractsRange"))}</div>`;

  const inactiveList = document.getElementById("inactiveCustomersList");
  inactiveList.innerHTML = report.inactiveCustomers.length
    ? report.inactiveCustomers.map(item => `<article class="customer-action-item"><div><strong>${escapeHtml(item.name)}</strong><small>${escapeHtml(item.phone || tf("customer360.common.noPhone"))} — ${escapeHtml(item.representative || tf("reportsOverview.common.unspecified"))}</small></div><span>${escapeHtml(tf("reportsOverview.format.days", { count: item.daysInactive }))}</span></article>`).join("")
    : `<div class="empty-state">${escapeHtml(tf("reportsOverview.empty.inactive"))}</div>`;

  const needsFollowup = document.getElementById("customersNeedingFollowupList");
  needsFollowup.innerHTML = report.customersNeedingFollowup.length
    ? report.customersNeedingFollowup.map(item => `<article class="customer-action-item"><div><strong>${escapeHtml(item.name)}</strong><small>${escapeHtml(item.phone || tf("customer360.common.noPhone"))} — ${escapeHtml(item.representative || tf("reportsOverview.common.unspecified"))}</small></div><span class="${item.reason === "متابعة متأخرة" ? "critical" : "warning"}">${escapeHtml(reportsFollowupReasonLabel(item.reason))}</span></article>`).join("")
    : `<div class="empty-state">${escapeHtml(tf("reportsOverview.empty.followupsHealthy"))}</div>`;

  const leaderboard = document.getElementById("representativeLeaderboard");
  leaderboard.innerHTML = report.representativePerformance.length
    ? report.representativePerformance.slice(0, 8).map(item => `<article class="representative-rank-card rank-${item.rank}"><div class="rank-number">${item.rank}</div><div class="rank-main"><strong>${escapeHtml(item.name)}</strong><small>${escapeHtml(tf("reportsOverview.format.acceptedContractsValue", { count: item.accepted, value: reportCurrency(item.acceptedValue) }))}</small><div class="rank-progress"><span style="width:${Math.min(100, item.activityScore)}%"></span></div></div><div class="rank-stats"><b>${item.conversion.toFixed(1)}%</b><small>${escapeHtml(tf("reportsOverview.common.conversion"))}</small></div></article>`).join("")
    : `<div class="empty-state">${escapeHtml(tf("reportsOverview.empty.representatives"))}</div>`;

  const comparison = document.getElementById("representativeComparison");
  comparison.innerHTML = report.representativePerformance.length
    ? report.representativePerformance.slice(0, 8).map(item => `<article class="representative-comparison-row"><div><strong>${escapeHtml(item.name)}</strong><small>${escapeHtml(tf("reportsOverview.comparison.currentVsPrevious"))}</small></div><div class="comparison-metric"><span>${escapeHtml(tf("reportsOverview.common.value"))}</span><b class="${item.deltas.value >= 0 ? "positive" : "negative"}">${item.deltas.value >= 0 ? "+" : ""}${item.deltas.value.toFixed(1)}%</b></div><div class="comparison-metric"><span>${escapeHtml(tf("reportsOverview.common.conversion"))}</span><b class="${item.deltas.conversion >= 0 ? "positive" : "negative"}">${item.deltas.conversion >= 0 ? "+" : ""}${item.deltas.conversion.toFixed(1)}%</b></div></article>`).join("")
    : `<div class="empty-state">${escapeHtml(tf("reportsOverview.empty.comparison"))}</div>`;

  const yearly = report.yearlyTrend || [];
  const maxCount = Math.max(1, ...yearly.flatMap(item => [item.customers, item.followups, item.quotations]));
  const maxValue = Math.max(1, ...yearly.map(item => item.value));
  document.getElementById("reportsYearlyTrend").innerHTML = yearly.map(item => `
    <div class="yearly-trend-column"><div class="yearly-bars">
      <span class="customers" style="height:${item.customers / maxCount * 100}%" title="${escapeHtml(tf("reportsOverview.chart.customers", { count: item.customers }))}"></span>
      <span class="followups" style="height:${item.followups / maxCount * 100}%" title="${escapeHtml(tf("reportsOverview.chart.followups", { count: item.followups }))}"></span>
      <span class="quotations" style="height:${item.quotations / maxCount * 100}%" title="${escapeHtml(tf("reportsOverview.chart.contracts", { count: item.quotations }))}"></span>
      <span class="value" style="height:${item.value / maxValue * 100}%" title="${escapeHtml(tf("reportsOverview.chart.value", { value: reportCurrency(item.value) }))}"></span>
    </div><small>${escapeHtml(reportsMonthLabel(item.key))}</small></div>`).join("");

  const renderTopList = (id, items, valueRenderer) => {
    const container = document.getElementById(id);
    container.innerHTML = items.length
      ? items.map((item, index) => `<article class="top10-item"><span>${index + 1}</span><div><strong>${escapeHtml(item.name)}</strong>${item.subtitle ? `<small>${escapeHtml(item.subtitle)}</small>` : ""}</div><b>${valueRenderer(item)}</b></article>`).join("")
      : `<div class="empty-state">${escapeHtml(tf("reportsOverview.empty.data"))}</div>`;
  };

  renderTopList("topRepresentativesList", (report.topRepresentatives || []).map(item => ({ ...item, subtitle: tf("reportsOverview.format.acceptedConversion", { accepted: item.accepted, conversion: item.conversion.toFixed(1) }) })), item => reportCurrency(item.acceptedValue));
  renderTopList("topInterestsList", report.topInterests || [], item => item.count);
  renderTopList("topCustomersExecutiveList", (report.topCustomersByValue || []).map(item => ({ ...item, subtitle: tf("reportsOverview.format.contractsAccepted", { contracts: item.quotations, accepted: item.accepted }) })), item => reportCurrency(item.totalValue));
  renderTopList("topLossReasonsList", report.topLossReasons || [], item => item.count);

  const body = document.getElementById("representativePerformanceBody");
  body.innerHTML = report.representativePerformance.length
    ? report.representativePerformance.map(item => `<tr><td><strong>${escapeHtml(item.name)}</strong></td><td>${item.customers}</td><td>${item.followups}</td><td>${item.quotations}</td><td>${item.accepted}</td><td>${reportCurrency(item.value)}</td><td><span class="badge">${item.conversion.toFixed(1)}%</span></td></tr>`).join("")
    : `<tr><td colspan="7" class="empty-state">${escapeHtml(tf("reportsOverview.empty.performance"))}</td></tr>`;

  showDataStatus("reportsStatus", tf("reportsOverview.updatedAt", { time: new Date(report.generatedAt).toLocaleTimeString(l1Locale(), { hour: "2-digit", minute: "2-digit" }) }), "success");
}

function resetReportsFilters() {
  const now = new Date();
  const first = new Date(now.getFullYear(), now.getMonth(), 1);
  document.getElementById("reportsDateFrom").value = first.toISOString().slice(0, 10);
  document.getElementById("reportsDateTo").value = now.toISOString().slice(0, 10);
  document.getElementById("reportsRepresentativeFilter").value = "";
  document.getElementById("reportsSalesTarget").value = "100000";
  saveReportsTarget();
  renderReportsOverview();
}

function openReportsExportCenter() {
  if (!currentReportsSnapshot) renderReportsOverview();

  document.getElementById("executiveSummaryText").value =
    window.ReportsExportCenter.executiveSummary(currentReportsSnapshot);

  document.getElementById("reportsExportDialog").showModal();
}

function closeReportsExportCenter() {
  document.getElementById("reportsExportDialog").close();
}

function exportReportsExcel() {
  if (!currentReportsSnapshot) renderReportsOverview();
  try {
    window.ReportsExportCenter.createExcel(currentReportsSnapshot);
  } catch (error) {
    alert(error instanceof Error ? window.PetatoeLocalization?.translateMessage?.(error.message) || error.message : l1T('reportsOverview.export.excelError'));
  }
}

function exportReportsPdf() {
  if (!currentReportsSnapshot) renderReportsOverview();

  const popup = window.open("", "_blank");
  if (!popup) {
    alert(l1T('reportsOverview.export.popupRequired'));
    return;
  }

  popup.document.open();
  popup.document.write(window.ReportsExportCenter.pdfHtml(currentReportsSnapshot));
  popup.document.close();
}

async function exportReportsPng() {
  if (!currentReportsSnapshot) renderReportsOverview();

  const button = document.getElementById("exportReportsPngBtn");
  button.disabled = true;
  button.textContent = l1T('reportsOverview.export.creatingPng');

  try {
    await window.ReportsExportCenter.createPng(
      document.getElementById("reportsOverviewView"),
      currentReportsSnapshot
    );
  } catch (error) {
    alert(error instanceof Error ? window.PetatoeLocalization?.translateMessage?.(error.message) || error.message : l1T('reportsOverview.export.pngError'));
  } finally {
    button.disabled = false;
    button.textContent = l1T('reportsOverview.export.exportPng');
  }
}

function exportReportsCsv() {
  if (!currentReportsSnapshot) renderReportsOverview();
  const csv = window.ReportsEngine.toCsv(currentReportsSnapshot);
  downloadTextFile(
    `petatoe-reports-${new Date().toISOString().slice(0, 10)}.csv`,
    csv,
    "text/csv;charset=utf-8"
  );
}

function diagnosticsStatusLabel(status) {
  const keys = {
    passed: "diagnostics.status.passed",
    warning: "diagnostics.status.warning",
    critical: "diagnostics.status.critical"
  };
  return keys[status] ? l1T(keys[status]) : status;
}

function diagnosticsLocalizedField(test, field) {
  const value = test?.localization?.[field];
  return value?.key ? l1T(value.key, value.vars || {}) : String(test?.[field] || "");
}

function renderDiagnosticsReport(report) {
  latestDiagnosticsReport = report;

  document.getElementById("diagnosticsScore").textContent = `${report.evaluation.score}%`;
  document.getElementById("diagnosticsDuration").textContent = l1T("diagnostics.summary.duration", { value: formatDuration(report.duration_ms) });
  document.getElementById("diagnosticsPassed").textContent = report.evaluation.passed;
  document.getElementById("diagnosticsWarnings").textContent = report.evaluation.warnings;
  document.getElementById("diagnosticsCritical").textContent = report.evaluation.critical;
  document.getElementById("diagnosticsFinishedAt").textContent = l1DateTime(report.finished_at, { timeStyle: "medium" });
  document.getElementById("diagnosticsEnvironment").textContent = l1T("diagnostics.summary.environment", { value: report.environment });

  const tests = Array.isArray(report.evaluation?.tests) ? report.evaluation.tests : [];
  const groups = [];
  const seen = new Set();
  tests.forEach(test => {
    const groupKey = test?.localization?.category?.key || test.category || "";
    if (!seen.has(groupKey)) { seen.add(groupKey); groups.push(groupKey); }
  });
  document.getElementById("diagnosticsResults").innerHTML = groups.map(groupKey => {
    const grouped = tests.filter(test => (test?.localization?.category?.key || test.category || "") === groupKey);
    const heading = grouped.length ? diagnosticsLocalizedField(grouped[0], "category") : groupKey;
    return `
      <section class="diagnostics-group">
        <h4>${escapeHtml(heading)}</h4>
        <div class="diagnostics-test-list">
          ${grouped.map(test => `
            <article class="diagnostics-test ${test.status}">
              <div class="diagnostics-test-status"><span>${escapeHtml(diagnosticsStatusLabel(test.status))}</span></div>
              <div class="diagnostics-test-content">
                <strong>${escapeHtml(diagnosticsLocalizedField(test, "title"))}</strong>
                <p>${escapeHtml(diagnosticsLocalizedField(test, "detail"))}</p>
                ${test.status !== "passed" && diagnosticsLocalizedField(test, "recommendation")
                  ? `<small><b>${escapeHtml(l1T("diagnostics.test.recommendation"))}</b> ${escapeHtml(diagnosticsLocalizedField(test, "recommendation"))}</small>`
                  : ""}
              </div>
            </article>
          `).join("")}
        </div>
      </section>`;
  }).join("");

  document.getElementById("downloadDiagnosticsJsonBtn").disabled = false;
  document.getElementById("downloadDiagnosticsHtmlBtn").disabled = false;
}

function diagnosticsHtml(report) {
  const lang = window.PetatoeLocalization?.effectiveLanguage?.() === "en" ? "en" : "ar";
  const dir = lang === "en" ? "ltr" : "rtl";
  const align = dir === "rtl" ? "right" : "left";
  const rows = report.evaluation.tests.map(test => `
    <tr>
      <td>${escapeHtml(diagnosticsLocalizedField(test, "category"))}</td>
      <td>${escapeHtml(diagnosticsLocalizedField(test, "title"))}</td>
      <td>${escapeHtml(diagnosticsStatusLabel(test.status))}</td>
      <td>${escapeHtml(diagnosticsLocalizedField(test, "detail"))}</td>
      <td>${escapeHtml(diagnosticsLocalizedField(test, "recommendation"))}</td>
    </tr>
  `).join("");

  return `<!doctype html>
<html lang="${lang}" dir="${dir}">
<head>
<meta charset="utf-8">
<title>${escapeHtml(l1T("diagnostics.report.title"))}</title>
<style>
body{font-family:Arial,sans-serif;margin:32px;color:#172033}
h1,h2{margin:0 0 12px}
.summary{display:flex;gap:12px;flex-wrap:wrap;margin:20px 0}
.summary div{border:1px solid #ddd;border-radius:10px;padding:12px;min-width:120px}
table{width:100%;border-collapse:collapse}
th,td{border:1px solid #ddd;padding:9px;text-align:${align};vertical-align:top}
th{background:#f4f6f8}
footer{margin-top:24px;color:#667085;font-size:12px}
</style>
</head>
<body>
<h1>${escapeHtml(l1T("diagnostics.report.title"))}</h1>
<p>${escapeHtml(l1T("diagnostics.report.checkTime", { value: l1DateTime(report.finished_at) }))}</p>
<div class="summary">
<div><b>${escapeHtml(l1T("diagnostics.summary.score"))}</b><br>${report.evaluation.score}%</div>
<div><b>${escapeHtml(l1T("diagnostics.status.passed"))}</b><br>${report.evaluation.passed}</div>
<div><b>${escapeHtml(l1T("diagnostics.status.warning"))}</b><br>${report.evaluation.warnings}</div>
<div><b>${escapeHtml(l1T("diagnostics.status.critical"))}</b><br>${report.evaluation.critical}</div>
<div><b>${escapeHtml(l1T("diagnostics.summary.duration", { value: "" }).replace(/\s*[:：]\s*$/, ""))}</b><br>${Math.round(report.duration_ms)} ms</div>
</div>
<table>
<thead><tr><th>${escapeHtml(l1T("diagnostics.report.header.category"))}</th><th>${escapeHtml(l1T("diagnostics.report.header.test"))}</th><th>${escapeHtml(l1T("diagnostics.report.header.status"))}</th><th>${escapeHtml(l1T("diagnostics.report.header.details"))}</th><th>${escapeHtml(l1T("diagnostics.report.header.recommendation"))}</th></tr></thead>
<tbody>${rows}</tbody>
</table>
<footer>${escapeHtml(l1T("diagnostics.report.footer", { environment: report.environment, version: report.report_version }))}</footer>
</body>
</html>`;
}

function downloadTextFile(fileName, content, mimeType) {
  const blob = new Blob([content], { type: mimeType });
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = fileName;
  document.body.appendChild(link);
  link.click();
  link.remove();
  URL.revokeObjectURL(url);
}

async function runEnterpriseDiagnostics() {
  if (diagnosticsRunning) return;
  diagnosticsRunning = true;

  const button = document.getElementById("runDiagnosticsBtn");
  button.disabled = true;
  button.textContent = l1T("diagnostics.status.running");
  showDataStatus("diagnosticsStatus", l1T("diagnostics.status.runningDetail"), "info");

  try {
    const report = await window.DiagnosticsEngine.run();
    renderDiagnosticsReport(report);

    const type = report.evaluation.critical ? "error" : report.evaluation.warnings ? "info" : "success";
    showDataStatus("diagnosticsStatus", l1T("diagnostics.status.complete", {
      passed: report.evaluation.passed,
      warnings: report.evaluation.warnings,
      critical: report.evaluation.critical
    }), type);
  } catch (error) {
    showDataStatus("diagnosticsStatus", error instanceof Error ? error.message : l1T("diagnostics.error.runFallback"), "error");
  } finally {
    diagnosticsRunning = false;
    button.disabled = false;
    button.textContent = l1T("diagnostics.action.rerun");
  }
}

function componentLabel(key) {
  const translationKey = `systemHealth.smart.component.${key}`;
  const translated = l1T(translationKey);
  return translated === `[${translationKey}]` ? key : translated;
}

function severityLabel(severity) {
  const key = severity === "healthy" ? "healthy" : severity === "warning" ? "warning" : "critical";
  return l1T(`systemHealth.smart.level.${key}`);
}

function healthLocalizedField(item, field) {
  const value = item?.localization?.[field];
  return value?.key ? l1T(value.key, value.vars || {}) : String(item?.[field] || "");
}

function renderHealthTrend(history) {
  const container = document.getElementById("healthTrendChart");
  if (!container) return;

  if (!history?.length) {
    container.innerHTML = `<div class="empty-state">${escapeHtml(l1T("systemHealth.smart.empty.history"))}</div>`;
    return;
  }

  const width = 600;
  const height = 150;
  const padding = 18;
  const points = history.map((item, index) => {
    const x = history.length === 1 ? width / 2 : padding + index * ((width - padding * 2) / (history.length - 1));
    const y = height - padding - (item.score / 100) * (height - padding * 2);
    return { x, y, ...item };
  });

  const polyline = points.map(point => `${point.x},${point.y}`).join(" ");
  container.innerHTML = `
    <svg viewBox="0 0 ${width} ${height}" role="img" aria-label="${escapeHtml(l1T("systemHealth.smart.trendAria"))}">
      <line x1="${padding}" y1="${height - padding}" x2="${width - padding}" y2="${height - padding}" class="trend-axis"/>
      <line x1="${padding}" y1="${padding}" x2="${padding}" y2="${height - padding}" class="trend-axis"/>
      <polyline points="${polyline}" class="trend-line"/>
      ${points.map(point => `
        <circle cx="${point.x}" cy="${point.y}" r="4" class="trend-point">
          <title>${point.score}% — ${l1DateTime(point.timestamp, { timeStyle: "medium" })}</title>
        </circle>
      `).join("")}
    </svg>`;
}

function renderSmartHealthInsights(evaluation) {
  if (!evaluation) return;

  const badge = document.getElementById("smartHealthLevelBadge");
  if (badge) {
    const levelLabel = evaluation.level?.localization?.key
      ? l1T(evaluation.level.localization.key, evaluation.level.localization.vars || {})
      : evaluation.level?.label || severityLabel(evaluation.level?.key);
    badge.textContent = `${levelLabel} — ${evaluation.score}%`;
    badge.className = `smart-health-level ${evaluation.level.key}`;
  }

  const breakdown = document.getElementById("healthScoreBreakdown");
  if (breakdown) {
    breakdown.innerHTML = Object.entries(evaluation.components).map(([key, value]) => `
      <div class="score-breakdown-item">
        <div>
          <strong>${escapeHtml(componentLabel(key))}</strong>
          <small>${escapeHtml(l1T("systemHealth.smart.weight", { value: evaluation.weights[key] }))}</small>
        </div>
        <div class="score-progress"><span style="width:${Math.round(value)}%"></span></div>
        <b>${Math.round(value)}%</b>
      </div>
    `).join("");
  }

  const alerts = document.getElementById("smartAlertsList");
  if (alerts) {
    alerts.innerHTML = evaluation.alerts.map(alert => `
      <article class="smart-alert ${alert.severity}">
        <div>
          <strong>${escapeHtml(healthLocalizedField(alert, "title"))}</strong>
          <small>${escapeHtml(healthLocalizedField(alert, "detail"))}</small>
        </div>
        <span>${escapeHtml(severityLabel(alert.severity))}</span>
      </article>
    `).join("");
  }

  const recommendations = document.getElementById("healthRecommendationsList");
  if (recommendations) {
    const refs = Array.isArray(evaluation.recommendationLocalization) ? evaluation.recommendationLocalization : [];
    recommendations.innerHTML = evaluation.recommendations.map((item, index) => {
      const ref = refs[index];
      const value = ref?.key ? l1T(ref.key, ref.vars || {}) : item;
      return `<article class="health-recommendation"><span>${index + 1}</span><p>${escapeHtml(value)}</p></article>`;
    }).join("");
  }

  renderHealthTrend(evaluation.history);
}

function startSystemHealthAutoRefresh() {
  stopSystemHealthAutoRefresh();
  systemHealthTimer = window.setInterval(() => {
    const view = document.getElementById("systemHealthView");
    if (view && !view.classList.contains("hidden")) {
      loadSystemHealth(true, { refreshRetention: false });
      renderPerformanceMonitor();
    }
  }, 30000);
}

function stopSystemHealthAutoRefresh() {
  if (systemHealthTimer) {
    clearInterval(systemHealthTimer);
    systemHealthTimer = null;
  }
}

function customerT(key, fallback = "", vars = {}) {
  const value = window.PetatoeLocalization?.t?.(key, vars);
  return value && !/^\[.+\]$/.test(value) ? value : fallback;
}

function customerNeighborhoodLabel(id, name) {
  const lang=window.PetatoeLocalization?.effectiveLanguage?.()==="en"?"en":"ar";
  const geoLabel=window.KYUMGeography?.localizedDistrictLabel?.(id,name);
  if(geoLabel && (lang!=="en" || !/[\u0600-\u06FF]/.test(geoLabel))) return geoLabel;

  const normalizedName=normalizeCustomerNeighborhoodSearch(name);
  const geoDistricts=window.KYUMGeography?.getCatalog?.()?.districts||[];
  const row=(customerDistrictCatalog||[]).find(item=>String(item?.id||"")===String(id||""))
    ||geoDistricts.find?.(item=>String(item?.id||"")===String(id||""))
    ||(normalizedName
      ?[...(customerDistrictCatalog||[]),...geoDistricts].find(item=>
        [item?.name,item?.name_en,item?.nameEn].some(value=>normalizeCustomerNeighborhoodSearch(value)===normalizedName))
      :null)
    ||null;
  const sourceName=String(row?.name||name||"").trim();
  const sourceEnglish=String(row?.name_en||row?.nameEn||"").trim();
  if(lang==="en"&&sourceEnglish&&!/[\u0600-\u06FF]/.test(sourceEnglish))return sourceEnglish;
  const entityId=row?.id||id;
  const localized=window.PetatoeLocalization?.entityText?.("neighborhood", { id:entityId, name:sourceName, en:sourceEnglish, name_en:sourceEnglish });
  if(localized && !/^\[entity\.neighborhood\./.test(localized) && (lang!=="en" || !/[\u0600-\u06FF]/.test(localized))) return localized;
  if(lang==="en"){
    const translatedByName=window.PetatoeLocalization?.getRows?.().find?.(item=>
      String(item?.key||"").startsWith("entity.neighborhood.")
      && normalizeCustomerNeighborhoodSearch(item?.ar)===normalizedName
      && String(item?.en||"").trim()
      && !/[\u0600-\u06FF]/.test(String(item.en))
    );
    if(translatedByName?.en)return String(translatedByName.en).trim();
    if(sourceEnglish)return sourceEnglish;
    return sourceName&&!/[\u0600-\u06FF]/.test(sourceName)?sourceName:"";
  }
  return sourceName||localized||"";
}

function canManageCustomers(action = "edit") {
  return canScreenAction("customers", action);
}

function canDeleteCustomers() {
  return canScreenAction("customers", "delete");
}

async function loadCustomersFromSupabase(force = false) {
  if (customersLoading || (customersLoaded && !force)) return;
  if (!window.CustomersService) return;

  customersLoading = true;
  showDataStatus("customersStatus", navigator.onLine === false ? customerT("customers.loading.cached","جاري تحميل آخر بيانات العملاء المحفوظة...") : customerT("customers.loading","جاري تحميل بيانات العملاء..."), "info");

  try {
    const geographyReady=loadCustomerDistrictCatalog(false).catch(error=>{
      console.warn("Customer geography catalog load deferred:",error?.message||error);
      return customerDistrictCatalog;
    });
    customers = await window.CustomersService.listCustomers({ force });
    await geographyReady;
    customersLoaded = true;
    customersPage = 1;
    showDataStatus("customersStatus", formatOfflineCacheStatus(window.CustomersService.getLastReadStatus?.()), "info");
    refreshReferenceOptions();
    renderCustomers();
    renderReferenceCustomers();
    renderDashboard();
    renderRepresentatives();
  } catch (error) {
    console.error("Customer loading failed:", error);
    showDataStatus(
      "customersStatus",
      error instanceof Error ? window.PetatoeLocalization?.translateMessage?.(error.message) || error.message : customerT("customers.error.load","تعذر تحميل العملاء."),
      "error"
    );
  } finally {
    customersLoading = false;
  }
}

function filteredCustomers() {
  const query=(document.getElementById("customerSearch")?.value||"").trim().toLowerCase();
  return customers.filter(customer => !query || [customer.customerNumber,customer.name,customer.address,customer.phone,customer.googleMapsUrl].join(" ").toLowerCase().includes(query));
}

function renderCustomers() {
  const allRows=filteredCustomers(); const body=document.getElementById("customersTableBody"); const mobileCards=document.getElementById("customersMobileCards");
  const pageCount=Math.max(1,Math.ceil(allRows.length/CUSTOMERS_PAGE_SIZE)); if(customersPage>pageCount)customersPage=pageCount; const start=(customersPage-1)*CUSTOMERS_PAGE_SIZE; const rows=allRows.slice(start,start+CUSTOMERS_PAGE_SIZE);
  document.getElementById("addCustomerBtn")?.classList.toggle("hidden",!canManageCustomers("add"));
  const actions=c=>`<div class="row-actions"><button class="edit-btn customer-action-primary" data-details="${c.id}">${customerT("customers.action.view","عرض")}</button>${canManageFollowups("add")?`<button class="edit-btn customer-action-followup" data-add-followup="${c.id}">${customerT("customers.action.followup","متابعة")}</button>`:""}${canManageCustomers()?`<button class="edit-btn customer-action-edit" data-edit="${c.id}">${customerT("customers.action.edit","تعديل")}</button>`:""}${canDeleteCustomers()?`<button class="delete-btn customer-action-delete" data-delete="${c.id}">${customerT("customers.action.delete","حذف")}</button>`:""}</div>`;
  if(!rows.length){const m=customersLoaded?customerT("customers.empty","لا توجد نتائج مطابقة."):customerT("customers.loading","جاري تحميل بيانات العملاء..."); body.innerHTML=`<tr><td colspan="6" class="empty-state">${m}</td></tr>`; if(mobileCards)mobileCards.innerHTML=`<div class="customer-mobile-empty">${m}</div>`;}
  else { body.innerHTML=rows.map(c=>`<tr><td><strong>${escapeHtml(c.customerNumber||"—")}</strong></td><td><strong>${escapeHtml(c.name||"—")}</strong></td><td>${escapeHtml(customerNeighborhoodLabel(c.neighborhoodId,c.address)||"—")}</td><td>${escapeHtml(c.phone||"—")}</td><td>${c.googleMapsUrl?`<a class="text-btn" href="${escapeHtml(c.googleMapsUrl)}" target="_blank" rel="noopener noreferrer">${customerT("customers.action.openMap","فتح الموقع")}</a>`:"—"}</td><td>${actions(c)}</td></tr>`).join("");
    if(mobileCards)mobileCards.innerHTML=rows.map(c=>`<article class="customer-mobile-card"><header class="customer-mobile-card-head"><span class="customer-mobile-avatar" aria-hidden="true"><svg viewBox="0 0 24 24"><path d="M20 21a8 8 0 0 0-16 0"/><circle cx="12" cy="7" r="4"/></svg></span><div><span class="customer-mobile-kicker">${customerT("customers.col.name","name")}</span><strong class="customer-mobile-name">${escapeHtml(c.name||"—")}</strong><small>${escapeHtml(c.customerNumber||"—")}</small></div></header><div class="customer-mobile-details"><div><span>${customerT("customers.col.address","address")}</span><strong>${escapeHtml(customerNeighborhoodLabel(c.neighborhoodId,c.address)||"—")}</strong></div><div><span>${customerT("customers.col.mobile","mobile")}</span><strong>${escapeHtml(c.phone||"—")}</strong></div><div><span>${customerT("customers.col.maps","موقع Google Maps")}</span><strong>${c.googleMapsUrl?`<a href="${escapeHtml(c.googleMapsUrl)}" target="_blank" rel="noopener noreferrer">${customerT("customers.action.openMap","فتح الموقع")}</a>`:"—"}</strong></div></div><footer class="customer-mobile-card-actions row-actions">${actions(c)}</footer></article>`).join(""); }
  const info=document.getElementById("customersPaginationInfo"),pn=document.getElementById("customersPageNumber"),prev=document.getElementById("customersPrevPage"),next=document.getElementById("customersNextPage"); if(info)info.textContent=customerT("customers.count",`${allRows.length} عميل`,{count:allRows.length}); if(pn)pn.textContent=`${customersPage} / ${pageCount}`; if(prev)prev.disabled=customersPage<=1; if(next)next.disabled=customersPage>=pageCount;
}

function currentRole() {
  return window.CustomerAuth?.getState?.().profile?.role || "viewer";
}

function canManageReferenceData(action = "edit", screenKey = "settings") {
  return canScreenAction(screenKey, action);
}

function filteredRepresentativeRecords() {
  const search = (document.getElementById("representativesSearch")?.value || "")
    .trim()
    .toLowerCase();
  const status = document.getElementById("representativesStatusFilter")?.value || "";

  return representativeRecords.filter(rep => {
    const matchesSearch = !search || [
      rep.full_name,
      rep.representative_code,
      rep.phone,
      rep.email
    ].some(value => String(value || "").toLowerCase().includes(search));

    const matchesStatus = !status
      || (status === "active" && rep.is_active)
      || (status === "inactive" && !rep.is_active);

    return matchesSearch && matchesStatus;
  });
}

function representativeCustomerCount() { return 0; }

function renderRepresentatives() {
  const body = document.getElementById("representativesTableBody");
  if (!body) return;
  const rows = filteredRepresentativeRecords();
  const canManage = canManageReferenceData();
  if (!rows.length) {
    body.innerHTML = `<tr><td colspan="7" class="empty-state">${escapeHtml(customerT("representatives.empty","No matching representatives found."))}</td></tr>`;
    return;
  }
  body.innerHTML = rows.map(rep => {
    const customerCount = representativeCustomerCount(rep);
    const linkedTitle = customerCount ? `title="${escapeHtml(customerT("representatives.error.linkedDeleteTitle","Linked customers must be reassigned before deletion"))}"` : "";
    return `<tr class="${rep.is_active ? "" : "inactive-record"}">
      <td><strong>${escapeHtml(rep.representative_code || "—")}</strong></td><td><strong>${escapeHtml(rep.full_name || "—")}</strong></td>
      <td>${escapeHtml(rep.phone || "—")}</td><td>${escapeHtml(rep.email || "—")}</td>
      <td><span class="representative-customer-count">${customerCount}</span></td>
      <td><span class="record-status ${rep.is_active ? "active" : "inactive"}">${escapeHtml(customerT(rep.is_active?"representatives.status.active":"representatives.status.inactive",rep.is_active?"Active":"Suspended"))}</span></td>
      <td>${canManage ? `<div class="table-actions representative-actions">
        <button class="edit-btn" type="button" data-edit-representative="${rep.id}">${escapeHtml(customerT("representatives.action.edit","Edit"))}</button>
        <button class="${rep.is_active ? "warning-btn" : "activate-btn"}" type="button" data-toggle-representative="${rep.id}">${escapeHtml(customerT(rep.is_active?"representatives.action.deactivate":"representatives.action.activate",rep.is_active?"Deactivate":"Activate"))}</button>
        <button class="delete-btn" type="button" data-delete-representative="${rep.id}" ${linkedTitle}>${escapeHtml(customerT("representatives.action.delete","Delete"))}</button>
      </div>` : "—"}</td></tr>`;
  }).join("");
}

async function toggleRepresentativeStatus(id) {
  if (!canManageReferenceData()) return;
  const record = representativeRecords.find(item => item.id === id);
  if (!record) return;
  const nextStatus = !record.is_active;
  const confirmKey = nextStatus ? "representatives.confirm.activate" : "representatives.confirm.deactivate";
  if (!confirm(customerT(confirmKey, nextStatus ? 'Reactivate representative “{name}”?' : 'Deactivate representative “{name}”?', { name: record.full_name }))) return;
  showDataStatus("representativesStatus", customerT(nextStatus?"representatives.status.changingActivate":"representatives.status.changingDeactivate",nextStatus?"Reactivating representative...":"Deactivating representative..."), "info");
  try {
    await window.ReferenceDataService.setRepresentativeStatus(id, nextStatus);
    await loadReferenceDataFromSupabase(true);
    showDataStatus("representativesStatus", customerT(nextStatus?"representatives.status.activated":"representatives.status.deactivated",nextStatus?"Representative activated successfully.":"Representative deactivated successfully."), "success");
  } catch (error) {
    showDataStatus("representativesStatus", error instanceof Error ? error.message : customerT("representatives.error.status","Unable to change representative status."), "error");
  }
}

async function deleteRepresentativeRecord(id) {
  if (!requireScreenAction("representatives", "delete", customerT("representatives.permission.delete","You do not have permission to delete sales representatives."))) return;
  if (!canManageReferenceData()) return;
  const record = representativeRecords.find(item => item.id === id);
  if (!record) return;
  const customerCount = representativeCustomerCount(record);
  if (customerCount > 0) {
    showDataStatus("representativesStatus", customerT("representatives.error.linkedCustomers","Cannot delete “{name}” because {count} customer(s) are linked. Reassign them or deactivate the representative.",{name:record.full_name,count:customerCount}), "error");
    return;
  }
  if (!confirm(customerT("representatives.confirm.delete",'Representative “{name}” will be permanently deleted. Continue?',{name:record.full_name}))) return;
  showDataStatus("representativesStatus", customerT("representatives.status.deleting","Deleting representative..."), "info");
  try {
    await window.ReferenceDataService.deleteRepresentative(id);
    await loadReferenceDataFromSupabase(true);
    showDataStatus("representativesStatus", customerT("representatives.status.deleted","Representative deleted successfully."), "success");
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    showDataStatus("representativesStatus", message.includes("foreign key") ? customerT("representatives.error.deleteLinked","The representative cannot be deleted because linked data exists. Deactivate instead.") : message || customerT("representatives.error.delete","Unable to delete representative."), "error");
  }
}

function renderReferenceData() {
  const canManage = canManageReferenceData();
  const renderItems = (records, type) => records.length ? records.map(item => `<div class="reference-item ${item.is_active ? "" : "inactive-record"}"><div><strong>${escapeHtml(item.name)}</strong><span class="record-status ${item.is_active ? "active" : "inactive"}">${escapeHtml(customerT(item.is_active?"referenceData.status.active":"referenceData.status.inactive",item.is_active?"Active":"Inactive"))}</span></div>${canManage ? `<div class="reference-item-actions"><button class="edit-btn" type="button" data-edit-reference="${item.id}" data-reference-type="${type}">${escapeHtml(customerT("referenceData.action.edit","Edit"))}</button><button class="delete-btn" type="button" data-delete-reference="${item.id}" data-reference-type="${type}">${escapeHtml(customerT("referenceData.action.delete","Delete"))}</button></div>` : ""}</div>`).join("") : `<div class="empty-state">${escapeHtml(customerT("referenceData.empty","No data has been recorded."))}</div>`;
  const interestsContainer = document.getElementById("settingsInterests");
  const reasonsContainer = document.getElementById("settingsReasons");
  if (interestsContainer) interestsContainer.innerHTML = renderItems(interestRecords, "interest");
  if (reasonsContainer) reasonsContainer.innerHTML = renderItems(reasonRecords, "reason");
  document.querySelectorAll(".reference-manage-action").forEach(button => button.classList.toggle("hidden", !canManage));
  renderReferenceCustomers();
}

function filteredReferenceCustomers() {
  const query=(document.getElementById("referenceCustomersSearch")?.value||"").trim().toLowerCase();
  return customers.filter(c=>!query||[c.customerNumber,c.name,c.address,c.phone].join(" ").toLowerCase().includes(query));
}

function syncReferenceCustomerFilters() {}

function renderReferenceCustomers() {
  const body=document.getElementById("referenceCustomersTableBody"); if(!body)return;
  const allRows=filteredReferenceCustomers(); const pageCount=Math.max(1,Math.ceil(allRows.length/REFERENCE_CUSTOMERS_PAGE_SIZE)); if(referenceCustomersPage>pageCount)referenceCustomersPage=pageCount; const start=(referenceCustomersPage-1)*REFERENCE_CUSTOMERS_PAGE_SIZE,rows=allRows.slice(start,start+REFERENCE_CUSTOMERS_PAGE_SIZE);
  document.getElementById("referenceAddCustomerBtn")?.classList.toggle("hidden",!canScreenAction("customers","add")); document.querySelectorAll(".customer-export-action").forEach(b=>b.classList.toggle("hidden",!canScreenAction("customers","export"))); document.querySelectorAll(".customer-import-action").forEach(b=>b.classList.toggle("hidden",!canScreenAction("customers","add")));
  if(!rows.length) body.innerHTML=`<tr><td colspan="6" class="empty-state">${escapeHtml(customerT(customersLoaded?"referenceData.customers.empty":"referenceData.customers.loading",customersLoaded?"No matching results.":"Loading customer data..."))}</td></tr>`;
  else body.innerHTML=rows.map(c=>`<tr><td><strong>${escapeHtml(c.customerNumber||"—")}</strong></td><td><strong>${escapeHtml(c.name||"—")}</strong></td><td>${escapeHtml(customerNeighborhoodLabel(c.neighborhoodId,c.address)||"—")}</td><td>${escapeHtml(c.phone||"—")}</td><td>${c.googleMapsUrl?`<a class="text-btn" href="${escapeHtml(c.googleMapsUrl)}" target="_blank" rel="noopener noreferrer">${escapeHtml(customerT("customers.action.openMap","Open location"))}</a>`:"—"}</td><td><div class="row-actions"><button class="edit-btn" type="button" data-reference-customer-details="${c.id}">${escapeHtml(customerT("referenceData.customers.open","Open"))}</button>${canScreenAction("customers","edit")?`<button class="edit-btn" type="button" data-reference-customer-edit="${c.id}">${escapeHtml(customerT("customers.action.edit","Edit"))}</button>`:""}${canScreenAction("customers","delete")?`<button class="delete-btn" type="button" data-reference-customer-delete="${c.id}">${escapeHtml(customerT("customers.action.delete","Delete"))}</button>`:""}</div></td></tr>`).join("");
  const info=document.getElementById("referenceCustomersPaginationInfo"),pn=document.getElementById("referenceCustomersPageNumber"),prev=document.getElementById("referenceCustomersPrevPage"),next=document.getElementById("referenceCustomersNextPage"); if(info)info.textContent=customerT("customers.count",`${allRows.length}`,{count:allRows.length}); if(pn)pn.textContent=`${referenceCustomersPage} / ${pageCount}`; if(prev)prev.disabled=referenceCustomersPage<=1; if(next)next.disabled=referenceCustomersPage>=pageCount;
}

function syncReferenceDataPanel() {
  const selected = document.getElementById("referenceDataSectionFilter")?.value || "interest";
  document.querySelectorAll("[data-reference-panel]").forEach(panel => {
    panel.classList.toggle(
      "hidden",
      panel.dataset.referencePanel !== selected
    );
  });
}

async function deleteReferenceItem(type, id) {
  if (!requireScreenAction("settings", "delete", customerT("referenceData.permission.delete","You do not have permission to delete reference data."))) return;
  if (!canManageReferenceData()) return;
  const records = type === "interest" ? interestRecords : reasonRecords;
  const record = records.find(item => item.id === id); if (!record) return;
  const item = customerT(type === "interest" ? "referenceData.item.interest" : "referenceData.item.reason", type === "interest" ? "interest category" : "no-sale reason");
  if (!confirm(customerT("referenceData.confirm.delete",'{item} “{name}” will be permanently deleted. Continue?',{item,name:record.name}))) return;
  showDataStatus("referenceDataStatus", customerT("referenceData.status.deleting",'Deleting {item}...',{item}), "info");
  try {
    if (type === "interest") await window.ReferenceDataService.deleteInterest(id); else await window.ReferenceDataService.deleteReason(id);
    referenceDataLoaded = false; await loadReferenceDataFromSupabase(true); syncReferenceDataPanel();
    showDataStatus("referenceDataStatus", customerT("referenceData.status.deleted",'{item} deleted successfully.',{item}), "success");
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error); const isLinked = /foreign key|violates|referenced|23503/i.test(message);
    showDataStatus("referenceDataStatus", isLinked ? customerT("referenceData.error.linked",'Cannot delete {item} because it is used by current data. Set it to Inactive instead.',{item}) : message || customerT("referenceData.error.delete",'Unable to delete {item}.',{item}), "error");
  }
}

function openRepresentativeDialog(record = null) {
  const action = record ? "edit" : "add";
  if (!requireScreenAction("representatives", action, customerT("representatives.permission.manage","You do not have permission to manage sales representatives."))) return;
  editingRepresentativeId = record?.id || null;
  document.getElementById("representativeDialogTitle").textContent = customerT(record?"representatives.dialog.editTitle":"representatives.dialog.addTitle",record?"Edit Sales Representative":"Add Sales Representative");
  document.getElementById("representativeId").value = record?.id || ""; document.getElementById("representativeCode").value = record?.representative_code || ""; document.getElementById("representativeName").value = record?.full_name || ""; document.getElementById("representativePhone").value = record?.phone || ""; document.getElementById("representativeEmail").value = record?.email || ""; document.getElementById("representativeActive").value = String(record?.is_active ?? true); document.getElementById("representativeDialog").showModal();
}

function closeRepresentativeDialog() {
  document.getElementById("representativeDialog").close();
  document.getElementById("representativeForm").reset();
  editingRepresentativeId = null;
}

async function saveRepresentativeForm(event) {
  const action = editingRepresentativeId ? "edit" : "add";
  if (!requireScreenAction("representatives", action, customerT("representatives.permission.save","You do not have permission to save sales representatives."))) return;
  event.preventDefault();
  try {
    await window.ReferenceDataService.saveRepresentative({id:editingRepresentativeId,representative_code:document.getElementById("representativeCode").value,full_name:document.getElementById("representativeName").value,phone:document.getElementById("representativePhone").value,email:document.getElementById("representativeEmail").value,is_active:document.getElementById("representativeActive").value === "true"});
    closeRepresentativeDialog(); referenceDataLoaded = false; await loadReferenceDataFromSupabase(true);
  } catch (error) { alert(error instanceof Error ? error.message : customerT("representatives.error.save","Unable to save representative.")); }
}

function openReferenceDialog(type, record = null) {
  const action = record ? "edit" : "add";
  if (!requireScreenAction("settings", action, customerT("referenceData.permission.manage","You do not have permission to manage reference data."))) return;
  editingReferenceItemId = record?.id || null;
  const item = customerT(type === "interest" ? "referenceData.item.interest" : "referenceData.item.reason", type === "interest" ? "interest category" : "no-sale reason");
  document.getElementById("referenceDialogTitle").textContent = customerT(record?"referenceData.dialog.editTitle":"referenceData.dialog.addItemTitle",record?'Edit {item}':'Add {item}',{item});
  document.getElementById("referenceItemId").value = record?.id || ""; document.getElementById("referenceItemType").value = type; document.getElementById("referenceItemName").value = record?.name || ""; document.getElementById("referenceItemActive").value = String(record?.is_active ?? true); document.getElementById("referenceItemDialog").showModal();
}

function closeReferenceDialog() {
  document.getElementById("referenceItemDialog").close();
  document.getElementById("referenceItemForm").reset();
  editingReferenceItemId = null;
}

async function saveReferenceForm(event) {
  const action = editingReferenceItemId ? "edit" : "add";
  if (!requireScreenAction("settings", action, customerT("referenceData.permission.save","You do not have permission to save reference data."))) return;
  event.preventDefault();
  const type = document.getElementById("referenceItemType").value; const payload = {id:editingReferenceItemId,name:document.getElementById("referenceItemName").value,is_active:document.getElementById("referenceItemActive").value === "true"};
  try { if (type === "interest") await window.ReferenceDataService.saveInterest(payload); else await window.ReferenceDataService.saveReason(payload); closeReferenceDialog(); referenceDataLoaded = false; await loadReferenceDataFromSupabase(true); }
  catch (error) { alert(error instanceof Error ? error.message : customerT("referenceData.error.save","Unable to save reference data.")); }
}

function syncCustomerContactPersonField() {
  const type = document.getElementById("customerType")?.value;
  const field = document.getElementById("customerContactPersonField");
  const input = document.getElementById("customerContactPerson");
  const isCompany = type === "شركة";
  if (!field || !input) return;
  field.classList.toggle("hidden", !isCompany);
  input.required = isCompany;
  if (!isCompany) {
    input.value = "";
    input.setCustomValidity("");
  }
}

async function openCustomerDialog(customer=null) {
  const action=customer?"edit":"add"; if(!requireScreenAction("customers",action,l1T(customer ? "customers.permission.edit" : "customers.permission.add")))return;
  const dialog=document.getElementById("customerDialog"),form=document.getElementById("customerForm"),submitButton=form?.querySelector('button[type="submit"]'); editingId=customer?.id||null; document.getElementById("dialogTitle").textContent=customer?customerT("customers.dialog.edit","تعديل بيانات العميل"):customerT("customers.dialog.add","إضافة عميل جديد"); dialog?.showModal(); dialog?.classList.add("is-loading"); if(submitButton){submitButton.disabled=true;submitButton.textContent=customerT("customers.dialog.loading","جاري تحميل البيانات...");}
  try {
    const record=customer?.id&&window.CustomersService?.getCustomerById?await window.CustomersService.getCustomerById(customer.id):customer;
    editingId=record?.id||null;
    document.getElementById("customerId").value=record?.id||"";
    document.getElementById("customerCode").value=record?.customerNumber||record?.code||"";
    document.getElementById("customerName").value=record?.name||"";
    document.getElementById("customerPhone").value=record?.phone||"";
    document.getElementById("customerGoogleMapsUrl").value=record?.googleMapsUrl||"";
    await loadCustomerDistrictCatalog(false);
    bindCustomerNeighborhoodSearch();
    setCustomerNeighborhood(record?.neighborhoodId||"",record?.address||"");
  }
  catch(error){console.error("Customer hydration failed",error);alert(error instanceof Error?(window.PetatoeLocalization?.translateMessage?.(error.message)||error.message):l1T("customers.error.loadOne"));dialog?.close();editingId=null;}
  finally{dialog?.classList.remove("is-loading");if(submitButton){submitButton.disabled=false;submitButton.textContent=l1T("customers.dialog.save");}}
}

function closeCustomerDialog() {
  document.getElementById("customerDialog").close();
  document.getElementById("customerForm").reset();
  setCustomerInterestDropdownOpen(false);
  syncCustomerInterestCheckboxes();
  editingId = null;
}

async function handleCustomerSubmit(event) {
  const action=editingId?"edit":"add"; if(!requireScreenAction("customers",action,l1T("customers.permission.save")))return; event.preventDefault();
  if(!canManageCustomers()){alert(l1T("customers.permission.manage"));return;}
  const code=document.getElementById("customerCode")?.value.trim()||"",name=document.getElementById("customerName")?.value.trim()||"",address=document.getElementById("customerAddress")?.value.trim()||"",neighborhoodId=document.getElementById("customerNeighborhoodId")?.value||"",googleMapsUrl=document.getElementById("customerGoogleMapsUrl")?.value.trim()||"",phone=normalizePhone(document.getElementById("customerPhone")?.value||"");
  if(!neighborhoodId){const addressInput=document.getElementById("customerAddress");addressInput?.setCustomValidity(l1T("customers.validation.neighborhood"));addressInput?.reportValidity();return;}
  if(!code){alert(l1T("customers.validation.code"));document.getElementById("customerCode")?.focus();return;} if(!name){alert(l1T("customers.validation.name"));document.getElementById("customerName")?.focus();return;} if(!isValidSaudiMobile(phone)){alert(l1T("customers.validation.mobile"));document.getElementById("customerPhone")?.focus();return;}
  try{const dup=await findCustomerByPhone(phone,editingId);if(dup){alert(duplicateCustomerWarningMessage(dup,phone));return;}const btn=event.submitter;if(btn){btn.disabled=true;btn.textContent=l1T("customers.dialog.saving");}await window.CustomersService.saveCustomer({id:editingId,updatedAt:editingId?(customers.find(x=>String(x.id)===String(editingId))?.updatedAt||""):"",customerNumber:code,name,address,neighborhoodId,googleMapsUrl,phone});closeCustomerDialog();customersLoaded=false;await loadCustomersFromSupabase(true);}catch(error){alert(error instanceof Error?(window.PetatoeLocalization?.translateMessage?.(error.message)||error.message):l1T("customers.error.save"));}finally{const btn=event.submitter;if(btn){btn.disabled=false;btn.textContent=l1T("customers.dialog.save");}}
}

async function deleteCustomer(id) {
  if (!requireScreenAction("customers", "delete", l1T("customers.permission.delete"))) return;
  if (!canDeleteCustomers()) {
    alert(l1T("customers.permission.deleteAdmin"));
    return;
  }

  const customer = customers.find(item => item.id === id);
  if (!customer) return;
  if (!confirm(l1T("customers.confirm.delete", { name: customer.name }))) return;

  try {
    const result = await window.CustomersService.deleteCustomer(customer);
    if (result?.queued) {
      customers = customers.filter(item => String(item.id) !== String(customer.id));
      followups = followups.filter(item => String(item.customerId) !== String(customer.id));
      quotations = quotations.filter(item => String(item.customerId) !== String(customer.id));
      customersLoaded = true;
      renderCustomers();
      renderReferenceCustomers();
      renderFollowups();
      renderQuotations();
      renderDashboard();
      return;
    }
    customersLoaded = false;
    await loadCustomersFromSupabase(true);
  } catch (error) {
    alert(error instanceof Error ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message) : l1T("customers.error.delete"));
  }
}


function customerById(id) {
  return customers.find(customer => customer.id === id);
}

function canManageFollowups(action = "edit") {
  return canScreenAction("followups", action);
}

async function loadFollowupsFromSupabase(force = false) {
  if (followupsLoading || (followupsLoaded && !force)) return;
  if (!window.FollowupsService) return;

  followupsLoading = true;
  showDataStatus("followupsStatus", navigator.onLine === false ? customerT("followups.loading.cached","جاري تحميل آخر بيانات المتابعات المحفوظة...") : customerT("followups.loading","جاري تحميل المتابعات..."), "info");

  try {
    followups = await window.FollowupsService.listFollowups({ force });
    followupsLoaded = true;
    followupsPage = 1;
    showDataStatus("followupsStatus", formatOfflineCacheStatus(window.FollowupsService.getLastReadStatus?.()), "info");
    renderFollowups();
    renderDashboard();
  } catch (error) {
    console.error("Follow-up loading failed:", error);
    showDataStatus(
      "followupsStatus",
      error instanceof Error ? window.PetatoeLocalization?.translateMessage?.(error.message) || error.message : customerT("followups.error.load","تعذر تحميل المتابعات."),
      "error"
    );
  } finally {
    followupsLoading = false;
  }
}

function filteredFollowups() {
  const query = document.getElementById("followupSearch").value.trim().toLowerCase();
  const status = document.getElementById("followupStatusFilter").value;
  const rep = document.getElementById("followupRepFilter").value;

  return [...followups]
    .filter(item => {
      const customer = customerById(item.customerId);
      if (!customer) return false;
      const searchable = [
        customer.name,
        customer.phone,
        item.representative,
        item.result,
        item.quotationNumber
      ].join(" ").toLowerCase();

      return (!query || searchable.includes(query))
        && (!status || followupStatus(item) === status)
        && (!rep || item.representative === rep);
    })
    .sort((a, b) => String(b.contactDate).localeCompare(String(a.contactDate)));
}

function renderFollowups() {
  const counts = {
    total: followups.length,
    today: followups.filter(item => followupStatus(item) === "today").length,
    overdue: followups.filter(item => followupStatus(item) === "overdue").length,
    upcoming: followups.filter(item => followupStatus(item) === "upcoming").length
  };

  const followupKpiIcons = [
    `<svg viewBox="0 0 24 24"><path d="M8 7V3m8 4V3M4 11h16"/><rect x="3" y="5" width="18" height="16" rx="3"/></svg>`,
    `<svg viewBox="0 0 24 24"><path d="m9 12 2 2 4-4"/><path d="M5 3h14a2 2 0 0 1 2 2v14H3V5a2 2 0 0 1 2-2Z"/></svg>`,
    `<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>`,
    `<svg viewBox="0 0 24 24"><path d="M6 19V8m6 11V5m6 14v-7"/><path d="M4 19h16"/></svg>`
  ];
  document.getElementById("followupStats").innerHTML = [
    [customerT("followups.stats.total","إجمالي المتابعات"), counts.total],
    [customerT("followups.stats.today","متابعات اليوم"), counts.today],
    [customerT("followups.stats.overdue","المتابعات المتأخرة"), counts.overdue],
    [customerT("followups.stats.upcoming","المتابعات القادمة"), counts.upcoming]
  ].map(([label, value], index) =>
    `<article class="followup-stat"><span class="petatoe-followup-kpi-icon" aria-hidden="true">${followupKpiIcons[index]}</span><span>${label}</span><strong>${value}</strong></article>`
  ).join("");

  const allRows = filteredFollowups();
  const body = document.getElementById("followupsTableBody");
  const pageCount = Math.max(1, Math.ceil(allRows.length / FOLLOWUPS_PAGE_SIZE));

  if (followupsPage > pageCount) followupsPage = pageCount;
  const start = (followupsPage - 1) * FOLLOWUPS_PAGE_SIZE;
  const rows = allRows.slice(start, start + FOLLOWUPS_PAGE_SIZE);

  document.getElementById("addFollowupBtn")?.classList.toggle("hidden", !canManageFollowups("add"));

  if (!rows.length) {
    body.innerHTML = `<tr><td colspan="10" class="empty-state">${
      followupsLoaded ? customerT("followups.empty","لا توجد متابعات مطابقة.") : customerT("followups.loading","جاري تحميل المتابعات...")
    }</td></tr>`;
  } else {
    body.innerHTML = rows.map(item => {
      const customer = customerById(item.customerId);
      const status = followupStatus(item);
      return `
        <tr>
          <td><strong>${escapeHtml(customer?.name || item.customerName || customerT("customers.unknown","عميل غير معروف"))}</strong></td>
          <td>${escapeHtml(customer?.phone || item.customerPhone || "—")}</td>
          <td>${formatDate(item.contactDate)}</td>
          <td><span class="badge">${escapeHtml(followupMethodLabel(item.method))}</span></td>
          <td>${escapeHtml(item.representative || "—")}</td>
          <td>${escapeHtml(followupResultLabel(item.result))}</td>
          <td>${escapeHtml(item.quotationNumber || "—")}</td>
          <td>${formatDate(item.nextFollowupDate)}</td>
          <td><span class="status-badge status-${status}">${statusLabel(status)}</span></td>
          <td>
            <div class="row-actions">
              ${canManageFollowups("edit") ? `<button class="edit-btn" data-edit-followup="${item.id}">${customerT("customers.action.edit","تعديل")}</button>` : ""}
              ${canManageFollowups("delete") ? `<button class="delete-btn" data-delete-followup="${item.id}">${customerT("customers.action.delete","حذف")}</button>` : ""}
            </div>
          </td>
        </tr>`;
    }).join("");
  }

  const info = document.getElementById("followupsPaginationInfo");
  const pageNumber = document.getElementById("followupsPageNumber");
  const prev = document.getElementById("followupsPrevPage");
  const next = document.getElementById("followupsNextPage");

  if (info) info.textContent = customerT("followups.count",`${allRows.length} متابعة`,{count:allRows.length});
  if (pageNumber) pageNumber.textContent = `${followupsPage} / ${pageCount}`;
  if (prev) prev.disabled = followupsPage <= 1;
  if (next) next.disabled = followupsPage >= pageCount;
}

async function openFollowupDialog(customerId = null, followup = null) {
  const action = followup ? "edit" : "add";
  if (!requireScreenAction("followups", action, l1T(followup ? "followups.permission.edit" : "followups.permission.add"))) return;
  if (!(await ensureOperationalReferenceData())) return;
  editingFollowupId = followup?.id || null;
  document.getElementById("followupDialogTitle").textContent =
    followup ? customerT("followups.dialog.edit","تعديل المتابعة") : customerT("followups.dialog.add","إضافة متابعة جديدة");
  document.getElementById("followupId").value = followup?.id || "";
  document.getElementById("followupCustomer").value = followup?.customerId || customerId || customers[0]?.id || "";
  document.getElementById("followupContactDate").value = followup?.contactDate || todayIso();
  document.getElementById("followupMethod").value = followup?.method || "اتصال";
  document.getElementById("followupRepresentative").value = operationalDefaultRepresentativeId(
    followup?.representativeId || customerById(customerId)?.representativeId
  );
  document.getElementById("followupResult").value = followup?.result || "تم التواصل";
  document.getElementById("followupQuotationNumber").value = followup?.quotationNumber || "";
  document.getElementById("followupNoSaleReason").value = followup?.noSaleReasonId || "";
  document.getElementById("nextFollowupDate").value = followup?.nextFollowupDate || "";
  document.getElementById("followupCompleted").value = String(followup?.completed || false);
  document.getElementById("followupNotes").value = followup?.notes || "";
  document.getElementById("followupDialog").showModal();
}

// A17.2.2.1 — reuse the canonical follow-up dialog and permission checks.
window.PetatoeA17FollowupBridge = Object.freeze({
  async open(customerId, contacted = false) {
    if (!customerId || !canManageFollowups("add")) return;
    await openFollowupDialog(customerId);
    const dialog = document.getElementById("followupDialog");
    if (!dialog?.open || !contacted) return;
    const completed = document.getElementById("followupCompleted");
    const result = document.getElementById("followupResult");
    if (completed) completed.value = "true";
    if (result) result.value = "تم التواصل";
  }
});

function closeFollowupDialog() {
  pendingDailySuggestionCompletion = null;
  document.getElementById("followupDialog").close();
  document.getElementById("followupForm").reset();
  editingFollowupId = null;
}

async function handleFollowupSubmit(event) {
  const action = editingFollowupId ? "edit" : "add";
  if (!requireScreenAction("followups", action, l1T("followups.permission.save"))) return;
  event.preventDefault();

  if (!canManageFollowups(action)) {
    alert(l1T("followups.permission.manage"));
    return;
  }

  const customerId = document.getElementById("followupCustomer").value;
  const representativeId = document.getElementById("followupRepresentative").value;

  if (!customerId) {
    alert(customerT("followups.error.chooseCustomer","اختر العميل."));
    return;
  }

  if (!representativeId) {
    alert(customerT("followups.error.chooseRep","اختر المندوب المسؤول."));
    return;
  }

  const submitButton = event.submitter;
  try {
    if (submitButton) {
      submitButton.disabled = true;
      submitButton.textContent = customerT("followups.dialog.saving","جاري الحفظ...");
    }

    const followupPayload = {
      id: editingFollowupId,
      updatedAt: editingFollowupId ? (followups.find(item => String(item.id) === String(editingFollowupId))?.updatedAt || "") : "",
      customerId,
      contactDate: document.getElementById("followupContactDate").value,
      method: document.getElementById("followupMethod").value,
      representativeId,
      result: document.getElementById("followupResult").value,
      quotationNumber: document.getElementById("followupQuotationNumber").value,
      noSaleReasonId: document.getElementById("followupNoSaleReason").value || null,
      nextFollowupDate: document.getElementById("nextFollowupDate").value,
      completed: document.getElementById("followupCompleted").value === "true",
      notes: document.getElementById("followupNotes").value
    };

    const savedFollowupId = await window.FollowupsService.saveFollowup(followupPayload);
    let suggestionCompletionError = null;
    const pendingSuggestion = pendingDailySuggestionCompletion;
    const matchingSuggestion = dailySuggestedSuggestionRows.find(item =>
      String(item.customer_id) === String(customerId)
      && (!pendingSuggestion?.suggestionId || String(item.suggestion_id) === String(pendingSuggestion.suggestionId))
    ) || dailySuggestedSuggestionRows.find(item => String(item.customer_id) === String(customerId));

    if (savedFollowupId) {
      try {
        const completedCount = await window.DailySuggestionsService?.completeForCustomer?.({
          customerId,
          suggestionId: pendingSuggestion?.suggestionId || matchingSuggestion?.suggestion_id || null,
          followupId: savedFollowupId
        });
        if (completedCount || matchingSuggestion) {
          dailySuggestedSuggestionRows = dailySuggestedSuggestionRows.filter(item => String(item.customer_id) !== String(customerId));
          const progress = dailySuggestedSuggestionProgress || { active: 0, completed: 0, total: 0 };
          dailySuggestedSuggestionProgress = { ...progress, active: Math.max(0, Number(progress.active || 0) - 1), completed: Number(progress.completed || 0) + 1 };
          renderDailySuggestedCustomers();
        }
      } catch (error) {
        suggestionCompletionError = error;
        console.error("Daily suggestion completion failed", error);
      }
    }

    pendingDailySuggestionCompletion = null;
    closeFollowupDialog();
    followupsLoaded = false;
    customersLoaded = false;
    await Promise.all([
      loadFollowupsFromSupabase(true),
      loadCustomersFromSupabase(true)
    ]);
    if (!document.getElementById("dailyOperationsView")?.classList.contains("hidden")) {
      // Refresh the permission-owned snapshot as well as suggestions so the
      // completed customer disappears from Suggestions and the saved follow-up
      // appears immediately in "المتابعات المنفذة اليوم".
      await loadDailyOperations(true);
    }
    if (suggestionCompletionError) {
      alert(l1T("followups.warning.suggestionUpdate", { error: suggestionCompletionError.message || l1T("shared.error.unknown") }));
    }
  } catch (error) {
    alert(error instanceof Error ? window.PetatoeLocalization?.translateMessage?.(error.message) || error.message : customerT("followups.error.save","تعذر حفظ المتابعة."));
  } finally {
    if (submitButton) {
      submitButton.disabled = false;
      submitButton.textContent = customerT("followups.dialog.save","حفظ المتابعة");
    }
  }
}

async function deleteFollowup(id) {
  if (!requireScreenAction("followups", "delete", customerT("followups.error.deletePermission","لا توجد صلاحية حذف المتابعات."))) return;
  if (!canManageFollowups("delete")) {
    alert(customerT("followups.error.deletePermission","لا توجد صلاحية لحذف المتابعات."));
    return;
  }

  const item = followups.find(followup => followup.id === id);
  if (!item) return;
  if (!confirm(customerT("followups.confirm.delete","هل تريد حذف هذه المتابعة؟"))) return;

  try {
    const result = await window.FollowupsService.deleteFollowup(item);
    if (result?.queued) {
      followups = followups.filter(row => String(row.id) !== String(item.id));
      followupsLoaded = true;
      renderFollowups();
      renderDashboard();
      return;
    }
    followupsLoaded = false;
    customersLoaded = false;
    await Promise.all([
      loadFollowupsFromSupabase(true),
      loadCustomersFromSupabase(true)
    ]);
  } catch (error) {
    alert(error instanceof Error ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message) : l1T("followups.error.delete"));
  }
}

function customer360TimelineIcon(type) {
  const icons = {
    customer: "C",
    followup: "F",
    quotation: "Q"
  };
  return icons[type] || "•";
}

function customer360TimelineStatusLabel(status) {
  const labels = {
    completed: "followups.status.completed",
    overdue: "followups.status.overdue",
    today: "followups.status.today",
    upcoming: "followups.status.upcoming",
    no_date: "customer360.timeline.noDate",
    accepted: "contracts.status.accepted",
    rejected: "contracts.status.rejected",
    open: "customer360.timeline.open",
    info: "customer360.timeline.info"
  };
  return labels[status] ? l1T(labels[status]) : (status || "—");
}

function renderCustomer360UnifiedTimeline(view) {
  const timelineContainer = document.getElementById("customer360UnifiedTimeline");
  if (!timelineContainer) return;

  const filtered = customer360ActivityFilter === "all"
    ? view.timeline
    : view.timeline.filter(item => item.type === customer360ActivityFilter);

  timelineContainer.innerHTML = filtered.length
    ? filtered.map(item => `
      <article class="customer360-activity-item type-${item.type} status-${item.status}">
        <div class="customer360-activity-icon">${escapeHtml(customer360TimelineIcon(item.type))}</div>
        <div class="customer360-activity-content">
          <div class="customer360-activity-head">
            <div>
              <strong>${escapeHtml(item.title)}</strong>
              <small>${escapeHtml(item.typeLabel)} · ${formatDate(item.date)}</small>
            </div>
            <span>${escapeHtml(customer360TimelineStatusLabel(item.status))}</span>
          </div>
          <p>${escapeHtml(item.detail || "—")}</p>
          <small>${escapeHtml(item.meta || "—")}</small>
        </div>
      </article>
    `).join("")
    : `<div class="empty-state">${escapeHtml(l1T("customer360.empty.timelineType"))}</div>`;
}

function customer360RiskClass(score) {
  const value = Number(score || 0);
  if (value >= 70) return "critical";
  if (value >= 45) return "high";
  if (value >= 20) return "medium";
  return "low";
}

function customer360PriorityLabelClass(key) {
  return ["critical", "high", "medium", "low"].includes(key)
    ? key
    : "low";
}

function customer360StatusClass(key) {
  const supported = ["active", "overdue", "needs_followup", "inactive", "today"];
  return supported.includes(key) ? key : "inactive";
}

function customer360Metric(label, value, detail = "") {
  return `
    <article class="customer360-metric">
      <span>${escapeHtml(label)}</span>
      <strong>${escapeHtml(String(value ?? "—"))}</strong>
      ${detail ? `<small>${escapeHtml(detail)}</small>` : ""}
    </article>
  `;
}

function showCustomerDetails(customerId) {
  const customer = customerById(customerId);
  if (!customer || !window.Customer360Engine) return;

  const view = window.Customer360Engine.build(customer, followups, quotations);
  currentCustomer360View = view;

  const dialog = document.getElementById("customerDetailsDialog");
  dialog.dataset.customerId = customerId;
  document.getElementById("customerDetailsTitle").textContent = `${customer.name} — Customer 360°`;
  document.getElementById("customerDetailsSubtitle").textContent = `${customer.customerNumber || l1T("customer360.common.noCode")} · ${customer.phone || l1T("customer360.common.noPhone")}`;

  const statusBadge = document.getElementById("customer360StatusBadge");
  statusBadge.textContent = view.status.label;
  statusBadge.className = `customer360-status ${customer360StatusClass(view.status.key)}`;

  const editButton = document.getElementById("customer360EditBtn");
  const followupButton = document.getElementById("customer360AddFollowupBtn");
  editButton.classList.toggle("hidden", !canManageCustomers());
  followupButton.classList.toggle("hidden", !canManageFollowups("add"));

  const profile = [
    [l1T("customers.col.code"), customer.customerNumber || "—"],
    [l1T("customers.col.name"), customer.name || "—"],
    [l1T("customers.col.address"), customerNeighborhoodLabel(customer.neighborhoodId,customer.address) || "—"],
    [l1T("customers.col.mobile"), customer.phone || "—"]
  ];

  const nextFollowup = view.followups.find(item => ["today", "upcoming"].includes(
    item.completed ? "completed" : (() => {
      const next = item.nextFollowupDate ? new Date(`${String(item.nextFollowupDate).slice(0, 10)}T00:00:00`) : null;
      if (!next) return "no_date";
      const today = new Date();
      today.setHours(0, 0, 0, 0);
      if (next < today) return "overdue";
      if (next.getTime() === today.getTime()) return "today";
      return "upcoming";
    })()
  ));

  document.getElementById("customerDetailsContent").innerHTML = `
    <section class="customer360-overview">
      <article class="customer360-status-card ${customer360StatusClass(view.status.key)}">
        <div><span>${escapeHtml(l1T("customer360.overview.status"))}</span><strong>${escapeHtml(view.status.label)}</strong><p>${escapeHtml(view.status.detail)}</p></div>
        <div class="customer360-last-contact">
          <span>${escapeHtml(l1T("customer360.overview.lastContact"))}</span>
          <strong>${view.lastContactDate ? formatDate(view.lastContactDate) : "—"}</strong>
          <small>${view.inactivityDays === null ? escapeHtml(l1T("customer360.overview.noDuration")) : escapeHtml(l1T("customer360.overview.daysAgo", { days: view.inactivityDays }))}</small>
        </div>
      </article>

      <div class="customer360-kpis">
        ${customer360Metric(l1T("customer360.kpi.followups"), view.totals.followups, l1T("customer360.kpi.overdue", { count: view.totals.overdueFollowups }))}
        ${customer360Metric(l1T("customer360.kpi.upcoming"), view.totals.upcomingFollowups, nextFollowup?.nextFollowupDate ? l1T("customer360.kpi.next", { date: formatDate(nextFollowup.nextFollowupDate) }) : l1T("customer360.kpi.noNext"))}
        ${customer360Metric(l1T("customer360.kpi.contracts"), view.totals.quotations, l1T("customer360.kpi.open", { count: view.totals.openQuotations }))}
        ${customer360Metric(l1T("customer360.kpi.contractValue"), formatCurrency(view.totals.totalQuotationValue), l1T("customer360.kpi.acceptedValue", { value: formatCurrency(view.totals.acceptedValue) }))}
        ${customer360Metric(l1T("customer360.kpi.conversion"), `${view.totals.conversionRate.toFixed(1)}%`, l1T("customer360.kpi.acceptedContracts", { count: view.totals.acceptedQuotations }))}
      </div>

      <section class="customer360-risk-dashboard">
        <article class="customer360-health-gauge ${customer360RiskClass(view.risk.score)}">
          <div class="customer360-gauge-ring" style="--score:${view.risk.healthScore}"><div><strong>${view.risk.healthScore}%</strong><span>${escapeHtml(l1T("customer360.risk.health"))}</span></div></div>
          <div><span>${escapeHtml(l1T("customer360.risk.score"))}</span><strong>${view.risk.score}%</strong><small>${escapeHtml(view.risk.priority.label)}</small></div>
        </article>
        <article class="customer360-risk-card">
          <div class="customer360-risk-card-head"><div><span>${escapeHtml(l1T("customer360.risk.priority"))}</span><strong>${escapeHtml(view.risk.priority.label)}</strong></div><b class="${customer360PriorityLabelClass(view.risk.priority.key)}">${escapeHtml(l1T("customer360.risk.percent", { score: view.risk.score }))}</b></div>
          <div class="customer360-risk-progress"><span class="${customer360RiskClass(view.risk.score)}" style="width:${view.risk.score}%"></span></div>
          <ul class="customer360-risk-reasons">${view.risk.reasons.slice(0, 4).map(reason => `<li>${escapeHtml(reason)}</li>`).join("")}</ul>
        </article>
        <article class="customer360-next-action">
          <span>${escapeHtml(l1T("customer360.next.title"))}</span><strong>${escapeHtml(view.risk.nextAction.title)}</strong><p>${escapeHtml(view.risk.nextAction.detail)}</p>
          <div class="customer360-next-action-metrics"><small>${escapeHtml(l1T("customer360.next.engagement", { value: view.risk.engagementScore }))}</small><small>${escapeHtml(l1T("customer360.next.response", { value: view.risk.responseRate.toFixed(1) }))}</small></div>
        </article>
      </section>

      <div class="customer360-value-kpis">
        ${customer360Metric(l1T("customer360.value.accepted"), formatCurrency(view.totals.acceptedValue), view.risk.valueTier.label)}
        ${customer360Metric(l1T("customer360.value.potential"), formatCurrency(view.risk.potentialValue), l1T("customer360.value.open", { value: formatCurrency(view.risk.openValue) }))}
        ${customer360Metric(l1T("customer360.value.rejected"), formatCurrency(view.risk.rejectedValue), l1T("customer360.value.reviewOpportunities"))}
        ${customer360Metric(l1T("customer360.value.engagement"), `${view.risk.engagementScore}%`, l1T("customer360.value.response", { value: view.risk.responseRate.toFixed(1) }))}
      </div>
    </section>

    <div class="customer360-layout">
      <section class="customer360-main">
        <article class="customer360-section">
          <div class="customer360-section-header"><div><h3>${escapeHtml(l1T("customer360.section.profile"))}</h3><p>${escapeHtml(l1T("customer360.section.profileNote"))}</p></div></div>
          <div class="customer-profile-grid customer360-profile-grid">${profile.map(([label, value]) => `<div class="profile-item"><span>${escapeHtml(label)}</span><strong>${escapeHtml(String(value ?? "—"))}</strong></div>`).join("")}</div>
        </article>
        <article class="customer360-section">
          <div class="customer360-section-header"><div><h3>${escapeHtml(l1T("customer360.section.contracts"))}</h3><p>${escapeHtml(l1T("customer360.section.contractsNote"))}</p></div><span>${escapeHtml(l1T("customer360.count.contracts", { count: view.totals.quotations }))}</span></div>
          ${view.quotations.length ? `<div class="customer360-quotation-list">${view.quotations.map(q => `<article><div><strong>${escapeHtml(q.code || q.quotationNumber || l1T("customer360.contract.noNumber"))}</strong><small>${formatDate(q.quotationDate || q.createdAt)} · ${escapeHtml(q.status ? quotationStatusLabel(q.status) : l1T("customer360.common.unspecified"))}</small></div><div><strong>${formatCurrency(q.amount)}</strong>${q.rejectionReason || q.noSaleReason ? `<small>${escapeHtml(q.rejectionReason || q.noSaleReason)}</small>` : ""}</div></article>`).join("")}</div>` : `<div class="empty-state">${escapeHtml(l1T("customer360.empty.contracts"))}</div>`}
        </article>
      </section>

      <aside class="customer360-side">
        <article class="customer360-section">
          <div class="customer360-section-header"><div><h3>${escapeHtml(l1T("customer360.section.followupSummary"))}</h3><p>${escapeHtml(l1T("customer360.section.followupSummaryNote"))}</p></div></div>
          <div class="customer360-followup-summary"><div><span>${escapeHtml(l1T("followups.status.completed"))}</span><strong>${view.totals.completedFollowups}</strong></div><div><span>${escapeHtml(l1T("followups.status.overdue"))}</span><strong>${view.totals.overdueFollowups}</strong></div><div><span>${escapeHtml(l1T("followups.status.upcoming"))}</span><strong>${view.totals.upcomingFollowups}</strong></div></div>
        </article>
        <article class="customer360-section">
          <div class="customer360-section-header"><div><h3>${escapeHtml(l1T("customer360.section.latestFollowup"))}</h3><p>${escapeHtml(l1T("customer360.section.latestFollowupNote"))}</p></div></div>
          ${view.latestFollowup ? `<div class="customer360-latest-card"><strong>${escapeHtml(view.latestFollowup.result ? followupResultLabel(view.latestFollowup.result) : l1T("customer360.common.followup"))}</strong><span>${formatDate(view.latestFollowup.contactDate || view.latestFollowup.createdAt)}</span><p>${escapeHtml(view.latestFollowup.method ? followupMethodLabel(view.latestFollowup.method) : "—")} · ${escapeHtml(view.latestFollowup.representative || "—")}</p>${view.latestFollowup.notes ? `<p>${escapeHtml(view.latestFollowup.notes)}</p>` : ""}</div>` : `<div class="empty-state">${escapeHtml(l1T("customer360.empty.followups"))}</div>`}
        </article>
      </aside>
    </div>

    <article class="customer360-section customer360-activity-section">
      <div class="customer360-section-header"><div><h3>${escapeHtml(l1T("customer360.section.activity"))}</h3><p>${escapeHtml(l1T("customer360.section.activityNote"))}</p></div><span>${escapeHtml(l1T("customer360.count.events", { count: view.timeline.length }))}</span></div>
      <div class="customer360-activity-summary">
        <article><span>${escapeHtml(l1T("customer360.activity.latest"))}</span><strong>${view.latestActivity ? formatDate(view.latestActivity.date) : "—"}</strong><small>${view.latestActivity ? escapeHtml(view.latestActivity.typeLabel) : escapeHtml(l1T("customer360.activity.none"))}</small></article>
        <article><span>${escapeHtml(l1T("customer360.activity.followups"))}</span><strong>${view.followups.length}</strong><small>${escapeHtml(l1T("customer360.activity.followupsTotal"))}</small></article>
        <article><span>${escapeHtml(l1T("customer360.activity.contracts"))}</span><strong>${view.quotations.length}</strong><small>${escapeHtml(l1T("customer360.activity.contractsTotal"))}</small></article>
      </div>
      <div class="customer360-activity-filters">
        <button type="button" class="customer360-activity-filter active" data-customer360-filter="all">${escapeHtml(l1T("customer360.filter.all"))}</button>
        <button type="button" class="customer360-activity-filter" data-customer360-filter="followup">${escapeHtml(l1T("customer360.filter.followups"))}</button>
        <button type="button" class="customer360-activity-filter" data-customer360-filter="quotation">${escapeHtml(l1T("customer360.filter.contracts"))}</button>
        <button type="button" class="customer360-activity-filter" data-customer360-filter="customer">${escapeHtml(l1T("customer360.filter.customer"))}</button>
      </div>
      <div id="customer360UnifiedTimeline" class="customer360-unified-timeline"></div>
    </article>

    <article class="customer360-section customer360-timeline-section">
      <div class="customer360-section-header"><div><h3>${escapeHtml(l1T("customer360.section.followupHistory"))}</h3><p>${escapeHtml(l1T("customer360.section.followupHistoryNote"))}</p></div><span>${escapeHtml(l1T("customer360.count.followups", { count: view.totals.followups }))}</span></div>
      ${view.followups.length ? `<div class="timeline customer360-timeline">${view.followups.map(item => `<div class="timeline-item"><span class="timeline-dot"></span><div class="timeline-card"><div class="timeline-card-header"><strong>${escapeHtml(item.result ? followupResultLabel(item.result) : l1T("customer360.common.followup"))}</strong><span>${formatDate(item.contactDate || item.createdAt)}</span></div><p>${escapeHtml(item.method ? followupMethodLabel(item.method) : "—")} · ${escapeHtml(item.representative || "—")}</p>${item.quotationNumber ? `<p>${escapeHtml(l1T("customer360.followup.contract", { number: item.quotationNumber }))}</p>` : ""}${item.notes ? `<p>${escapeHtml(item.notes)}</p>` : ""}${item.nextFollowupDate ? `<p>${escapeHtml(l1T("customer360.followup.next", { date: formatDate(item.nextFollowupDate) }))}</p>` : ""}</div></div>`).join("")}</div>` : `<div class="empty-state">${escapeHtml(l1T("customer360.empty.customerFollowups"))}</div>`}
    </article>
  `;

  document.querySelectorAll("[data-customer360-filter]").forEach(button => {
    button.addEventListener("click", () => {
      customer360ActivityFilter = button.dataset.customer360Filter;
      document.querySelectorAll("[data-customer360-filter]").forEach(item => item.classList.toggle("active", item === button));
      renderCustomer360UnifiedTimeline(view);
    });
  });

  customer360ActivityFilter = "all";
  renderCustomer360UnifiedTimeline(view);
  if (!dialog.open) dialog.showModal();
}

function dailyPerformanceSelectedDate() {
  return document.getElementById("dailyPerformanceDate")?.value
    || window.DailyPerformanceService?.localDate?.()
    || dailyLocalDate();
}

function dailyPerformanceFilteredRows() {
  const filter = document.getElementById(
    "dailyPerformanceRepresentativeFilter"
  )?.value || "";

  const rows = dailyPerformanceSnapshot?.rows || [];
  return filter
    ? rows.filter(item => item.key === filter)
    : rows;
}

function populateDailyPerformanceEmployees() {
  const select = document.getElementById(
    "dailyPerformanceRepresentativeFilter"
  );
  if (!select || !dailyPerformanceSnapshot) return;

  const selected = select.value;
  const options = dailyPerformanceSnapshot.rows.map(item => ({
    value: item.key,
    label: item.code
      ? `${item.name} — ${item.code}`
      : item.name
  }));

  select.innerHTML = [
    `<option value="">${escapeHtml(l1T('dailyPerformance.filter.allEmployees'))}</option>`,
    ...options.map(item =>
      `<option value="${escapeHtml(item.value)}">${escapeHtml(item.label)}</option>`
    )
  ].join("");

  if (options.some(item => item.value === selected)) {
    select.value = selected;
  }
}

function populateDailyTasksEmployees() {
  const select = document.getElementById("dailyTasksEmployeeFilter");
  if (!select || !dailyPerformanceSnapshot) return;

  const selected = select.value;
  const options = dailyPerformanceSnapshot.rows.map(item => ({
    value: item.key,
    label: item.code ? `${item.name} — ${item.code}` : item.name
  }));

  select.innerHTML = [
    `<option value="">${escapeHtml(l1T('dailyPerformance.filter.chooseEmployee'))}</option>`,
    ...options.map(item =>
      `<option value="${escapeHtml(item.value)}">${escapeHtml(item.label)}</option>`
    )
  ].join("");

  if (options.some(item => item.value === selected)) select.value = selected;
}

function resetDailyTasksReportView() {
  dailyTasksReportRequested = false;
  const container = document.getElementById("dailyPerformanceDetailContent");
  if (container && dailyPerformanceDetailType === "tasks") {
    container.innerHTML = `<div class="empty-state">${escapeHtml(l1T('dailyPerformance.activity.chooseEmployee'))}</div>`;
  }
}

function dailyPerformanceStatusIcon(completed) {
  return completed
    ? `<span class="daily-performance-status completed"><b>✓</b> ${escapeHtml(l1T('dailyPerformance.status.updated'))}</span>`
    : `<span class="daily-performance-status missed"><b>×</b> ${escapeHtml(l1T('dailyPerformance.status.notUpdated'))}</span>`;
}

function renderDailyPerformanceDetail() {
  if (!dailyPerformanceSnapshot) return;

  const rows = dailyPerformanceFilteredRows();
  const container = document.getElementById("dailyPerformanceDetailContent");
  const title = document.getElementById("dailyPerformanceDetailTitle");
  const subtitle = document.getElementById("dailyPerformanceDetailSubtitle");

  const configs = {
    tasks: {
      title: l1T("dailyPerformance.detail.tasksTitle"),
      subtitle: l1T("dailyPerformance.detail.tasksSubtitle")
    },
    targets: {
      title: l1T("dailyPerformance.detail.targetsTitle"),
      subtitle: l1T("dailyPerformance.detail.targetsSubtitle")
    },
    followups: {
      title: l1T("dailyPerformance.detail.followupsTitle"),
      subtitle: l1T("dailyPerformance.detail.followupsSubtitle")
    },
    customers: {
      title: l1T("dailyPerformance.detail.customersTitle"),
      subtitle: l1T("dailyPerformance.detail.customersSubtitle")
    },
    quotations: {
      title: l1T("dailyPerformance.detail.quotationsTitle"),
      subtitle: l1T("dailyPerformance.detail.quotationsSubtitle")
    },
    overdue: {
      title: l1T("dailyPerformance.detail.overdueTitle"),
      subtitle: l1T("dailyPerformance.detail.overdueSubtitle")
    }
  };

  const config = configs[dailyPerformanceDetailType] || configs.tasks;
  title.textContent = config.title;
  subtitle.textContent = config.subtitle;

  const taskControls = document.getElementById("dailyTasksReportControls");
  if (taskControls) taskControls.classList.toggle("hidden", dailyPerformanceDetailType !== "tasks");

  if (dailyPerformanceDetailType === "tasks") {
    const selectedEmployee = document.getElementById("dailyTasksEmployeeFilter")?.value || "";
    if (!dailyTasksReportRequested || !selectedEmployee) {
      container.innerHTML = `<div class="empty-state">${escapeHtml(l1T('dailyPerformance.activity.chooseEmployee'))}</div>`;
      return;
    }
    const taskRows = (dailyPerformanceSnapshot?.rows || []).filter(item => item.key === selectedEmployee);
    container.innerHTML = `
      <div class="daily-performance-task-cards">
        ${taskRows.map(item => `
          <article>
            <div class="daily-performance-task-card-head">
              <div>
                <strong>${escapeHtml(item.name)}</strong>
                <small>${escapeHtml(l1T("dailyPerformance.detail.completedOfTasks", { completed:item.completedTasks, total:item.taskStates.length }))}</small>
              </div>
              <b>${item.checklistRate}%</b>
            </div>
            <div class="daily-performance-task-list">
              ${item.taskStates.map(task => `
                <div>
                  ${dailyPerformanceStatusIcon(task.completed)}
                  <span>${escapeHtml(task.taskName)}</span>
                  <small>${task.completedAt ? dailyDateTime(task.completedAt) : "—"}</small>
                </div>
              `).join("")}
            </div>
          </article>
        `).join("") || `<div class="empty-state">${escapeHtml(l1T('dailyPerformance.empty.noData'))}</div>`}
      </div>`;
    return;
  }

  if (dailyPerformanceDetailType === "targets") {
    container.innerHTML = `
      <div class="daily-performance-target-cards">
        ${rows.map(item => `
          <article>
            <div class="daily-performance-target-card-head">
              <strong>${escapeHtml(item.name)}</strong>
              <span>${escapeHtml(l1T("dailyPerformance.detail.overallCompletion", { rate:item.completionRate }))}</span>
            </div>
            ${[
              [l1T("dailyPerformance.detail.customersTitle"), item.customers.length, item.targets.customers, item.targetRates.customers],
              [l1T("dailyPerformance.col.followups"), item.followups.length, item.targets.followups, item.targetRates.followups],
              [l1T("dailyPerformance.detail.quotationsTitle"), item.quotations.length, item.targets.quotations, item.targetRates.quotations]
            ].map(([label, actual, target, rate]) => `
              <div class="daily-performance-target-row">
                <div><span>${label}</span><strong>${actual} / ${target}</strong></div>
                <div class="daily-performance-target-track"><span style="width:${rate}%"></span></div>
                <b class="${rate >= 100 ? "met" : "pending"}">${rate}%</b>
              </div>
            `).join("")}
          </article>
        `).join("") || `<div class="empty-state">${escapeHtml(l1T('dailyPerformance.empty.noData'))}</div>`}
      </div>`;
    return;
  }

  const sourceMap = {
    followups: {
      rows: rows.flatMap(employee =>
        employee.followups.map(item => ({ employee, item }))
      ),
      headers: [l1T("dailyPerformance.col.employee"), l1T("dailyPerformance.col.customer"), l1T("dailyPerformance.col.method"), l1T("dailyPerformance.col.result"), l1T("dailyPerformance.col.nextAppointment")],
      cells: ({ employee, item }) => [
        employee.name,
        item.customerName || "—",
        item.method ? followupMethodLabel(item.method) : "—",
        item.result ? followupResultLabel(item.result) : "—",
        item.nextFollowupDate ? formatDate(item.nextFollowupDate) : "—"
      ]
    },
    customers: {
      rows: rows.flatMap(employee =>
        employee.customers.map(item => ({ employee, item }))
      ),
      headers: [l1T("dailyPerformance.col.employee"), l1T("dailyPerformance.col.customer"), l1T("dailyPerformance.col.classification"), l1T("dailyPerformance.col.contactPerson"), l1T("dailyPerformance.col.addedAt")],
      cells: ({ employee, item }) => [
        employee.name,
        item.name || "—",
        item.type || "—",
        item.contactPersonName || "—",
        dailyDateTime(item.createdAt || item.contactDate)
      ]
    },
    quotations: {
      rows: rows.flatMap(employee =>
        employee.quotations.map(item => ({ employee, item }))
      ),
      headers: [l1T("dailyPerformance.col.employee"), l1T("dailyPerformance.col.customer"), l1T("dailyPerformance.col.contractNumber"), l1T("dailyPerformance.col.status"), l1T("dailyPerformance.col.value")],
      cells: ({ employee, item }) => [
        employee.name,
        item.customerName || "—",
        item.code || item.quotationNumber || "—",
        item.status ? quotationStatusLabel(item.status) : "—",
        formatCurrency(item.amount || 0)
      ]
    },
    overdue: {
      rows: rows.flatMap(employee =>
        employee.overdueFollowups.map(item => ({ employee, item }))
      ),
      headers: [l1T("dailyPerformance.col.employee"), l1T("dailyPerformance.col.customer"), l1T("dailyPerformance.col.followupDate"), l1T("dailyPerformance.col.previousResult"), l1T("dailyPerformance.col.status")],
      cells: ({ employee, item }) => [
        employee.name,
        item.customerName || "—",
        formatDate(item.nextFollowupDate),
        item.result ? followupResultLabel(item.result) : "—",
        l1T("dailyPerformance.status.overdue")
      ]
    }
  };

  const source = sourceMap[dailyPerformanceDetailType];
  const tableRows = source?.rows || [];

  container.innerHTML = `
    <div class="table-wrap">
      <table class="daily-performance-detail-table">
        <thead>
          <tr>${source.headers.map(header => `<th>${escapeHtml(header)}</th>`).join("")}</tr>
        </thead>
        <tbody>
          ${tableRows.length
            ? tableRows.map(row => `
              <tr>${source.cells(row).map(value => `<td>${escapeHtml(String(value ?? "—"))}</td>`).join("")}</tr>
            `).join("")
            : `<tr><td colspan="${source.headers.length}" class="empty-state">${escapeHtml(l1T("dailyPerformance.empty.report"))}</td></tr>`
          }
        </tbody>
      </table>
    </div>`;
}

function renderDailyPerformanceReport() {
  if (!dailyPerformanceSnapshot) return;

  const rows = dailyPerformanceFilteredRows();
  const snapshot = dailyPerformanceSnapshot;
  const employeeCount = rows.length;
  const targetEmployeeCount = rows.filter(item => item.requiresTargets !== false).length;

  const totalTaskSlots = rows.reduce(
    (sum, item) => sum + item.taskStates.length,
    0
  );
  const completedTaskSlots = rows.reduce(
    (sum, item) => sum + item.completedTasks,
    0
  );

  const customersTargetMet = rows.filter(
    item => item.targetsMet.customers
  ).length;
  const followupsTargetMet = rows.filter(
    item => item.targetsMet.followups
  ).length;
  const quotationsTargetMet = rows.filter(
    item => item.targetsMet.quotations
  ).length;
  const overdue = rows.reduce(
    (sum, item) => sum + item.overdueFollowups.length,
    0
  );

  document.getElementById("dailyPerformanceEmployees").textContent =
    employeeCount;
  document.getElementById("dailyPerformanceChecklistRate").textContent =
    `${totalTaskSlots ? Math.round(completedTaskSlots / totalTaskSlots * 100) : 0}%`;
  document.getElementById("dailyPerformanceChecklistText").textContent =
    l1T("dailyPerformance.kpi.completedOf", { completed:completedTaskSlots, total:totalTaskSlots });
  document.getElementById("dailyPerformanceCustomersTargetMet").textContent =
    customersTargetMet;
  document.getElementById("dailyPerformanceCustomersTargetRate").textContent =
    l1T("dailyPerformance.kpi.targetEmployeeRate", { rate:targetEmployeeCount ? Math.round(customersTargetMet / targetEmployeeCount * 100) : 0 });
  document.getElementById("dailyPerformanceFollowupsTargetMet").textContent =
    followupsTargetMet;
  document.getElementById("dailyPerformanceFollowupsTargetRate").textContent =
    l1T("dailyPerformance.kpi.targetEmployeeRate", { rate:targetEmployeeCount ? Math.round(followupsTargetMet / targetEmployeeCount * 100) : 0 });
  document.getElementById("dailyPerformanceQuotationsTargetMet").textContent =
    quotationsTargetMet;
  document.getElementById("dailyPerformanceQuotationsTargetRate").textContent =
    l1T("dailyPerformance.kpi.targetEmployeeRate", { rate:targetEmployeeCount ? Math.round(quotationsTargetMet / targetEmployeeCount * 100) : 0 });
  document.getElementById("dailyPerformanceOverdue").textContent = overdue;

  document.getElementById("dailyPerformanceManagerNoteTitle").textContent =
    snapshot.managerNote?.title || l1T("dailyPerformance.manager.noneTitle");
  document.getElementById("dailyPerformanceManagerNoteText").textContent =
    snapshot.managerNote?.noteText || l1T("dailyPerformance.manager.noneText");
  document.getElementById("dailyPerformanceManagerNoteDate").textContent =
    snapshot.managerNote?.updatedAt
      ? dailyDateTime(snapshot.managerNote.updatedAt)
      : "—";

  const leaderboard = document.getElementById(
    "dailyPerformanceLeaderboard"
  );
  leaderboard.innerHTML = rows.length
    ? rows.slice(0, 10).map(item => `
      <article class="daily-performance-rank rank-${item.rank}">
        <span class="rank">${item.rank}</span>
        <div>
          <strong>${escapeHtml(item.name)}</strong>
          <small>${escapeHtml(l1T("dailyPerformance.ranking.summary", {tasks:item.completedTasks,followups:item.followups.length,customers:item.customers.length,quotations:item.quotations.length}))}</small>
          <div class="daily-performance-progress">
            <span style="width:${item.completionRate}%"></span>
          </div>
        </div>
        <div>
          <strong>${item.points}</strong>
          <small>${escapeHtml(l1T("dailyPerformance.ranking.points"))}</small>
        </div>
      </article>
    `).join("")
    : `<div class="empty-state">${escapeHtml(l1T('dailyPerformance.ranking.empty'))}</div>`;

  const matrixHead = document.getElementById("dailyTaskMatrixHead");
  const matrixBody = document.getElementById("dailyTaskMatrixBody");

  matrixHead.innerHTML = `
    <tr>
      <th>${escapeHtml(l1T("dailyPerformance.col.employee"))}</th>
      ${snapshot.definitions.map(definition =>
        `<th>${escapeHtml(definition.task_name)}</th>`
      ).join("")}
      <th>${escapeHtml(l1T("dailyPerformance.col.completion"))}</th>
    </tr>`;

  matrixBody.innerHTML = rows.length
    ? rows.map(item => `
      <tr>
        <td><strong>${escapeHtml(item.name)}</strong></td>
        ${item.taskStates.map(task => `
          <td>${dailyPerformanceStatusIcon(task.completed)}</td>
        `).join("")}
        <td><strong>${item.checklistRate}%</strong></td>
      </tr>
    `).join("")
    : `<tr><td colspan="${snapshot.definitions.length + 2}" class="empty-state">${escapeHtml(l1T("dailyPerformance.empty.noData"))}</td></tr>`;

  const body = document.getElementById("dailyPerformanceBody");
  body.innerHTML = rows.length
    ? rows.map(item => `
      <tr>
        <td><strong>${item.rank}</strong></td>
        <td>
          <strong>${escapeHtml(item.name)}</strong><br>
          <small>${escapeHtml(item.code || item.role || "—")}</small>
        </td>
        <td>
          <span class="daily-performance-checklist-summary">
            ${item.completedTasks}/${item.taskStates.length}
          </span>
        </td>
        <td>${item.customers.length} / ${item.targets.customers}</td>
        <td>${item.followups.length} / ${item.targets.followups}</td>
        <td>${item.quotations.length} / ${item.targets.quotations}</td>
        <td>
          <div class="daily-performance-target-badges">
            <span class="${item.targetsMet.customers ? "met" : "pending"}">${escapeHtml(l1T("dailyPerformance.activity.customers"))}</span>
            <span class="${item.targetsMet.followups ? "met" : "pending"}">${escapeHtml(l1T("dailyPerformance.col.followups"))}</span>
            <span class="${item.targetsMet.quotations ? "met" : "pending"}">${escapeHtml(l1T("dailyPerformance.employeeTargets.quotations"))}</span>
          </div>
        </td>
        <td class="${item.overdueFollowups.length ? "daily-performance-overdue-value" : ""}">
          ${item.overdueFollowups.length}
        </td>
        <td>
          <div class="daily-performance-table-progress">
            <span style="width:${item.completionRate}%"></span>
          </div>
          <small>${item.completionRate}%</small>
        </td>
        <td><strong>${item.points}</strong></td>
      </tr>
    `).join("")
    : `<tr><td colspan="10" class="empty-state">${escapeHtml(l1T('dailyPerformance.empty.filtered'))}</td></tr>`;

  renderDailyPerformanceDetail();
  renderDailyAlertsReport();
}

async function loadDailyPerformanceReport(force = false) {
  if (dailyPerformanceLoading || !window.DailyPerformanceService) return;
  dailyPerformanceLoading = true;

  showDataStatus(
    "dailyPerformanceStatus",
    l1T("dailyPerformance.status.loading"),
    "info"
  );

  try {
    if (force) {
      await Promise.all([
        loadCustomersFromSupabase(true),
        loadFollowupsFromSupabase(true),
        loadQuotationsFromSupabase(true)
      ]);
    }

    dailyPerformanceSnapshot =
      await window.DailyPerformanceService.loadReport(
        dailyPerformanceSelectedDate(),
        { customers, followups, quotations },
        { force }
      );

    dailyPerformanceSnapshot.alerts = window.DailyAlertsService
      ? await window.DailyAlertsService.list(dailyPerformanceSelectedDate())
      : [];

    populateDailyPerformanceEmployees();
    renderDailyPerformanceReport();
    await loadDailyActivityReport();
    showDataStatus(
      "dailyPerformanceStatus",
      l1T("dailyPerformance.status.updatedAt", { time:new Date().toLocaleTimeString(l1Locale(), {hour:"2-digit",minute:"2-digit"}) }),
      "success"
    );
  } catch (error) {
    showDataStatus(
      "dailyPerformanceStatus",
      error instanceof Error
        ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message)
        : l1T("dailyPerformance.error.load"),
      "error"
    );
  } finally {
    dailyPerformanceLoading = false;
  }
}

function resetDailyPerformanceFilters() {
  const date = document.getElementById("dailyPerformanceDate");
  const employee = document.getElementById(
    "dailyPerformanceRepresentativeFilter"
  );

  if (date) {
    date.value = window.DailyPerformanceService?.localDate?.()
      || dailyLocalDate();
  }
  if (employee) employee.value = "";

  const activityEmployee = document.getElementById("dailyActivityEmployeeFilter");
  const activityType = document.getElementById("dailyActivityTypeFilter");
  const tasksEmployee = document.getElementById("dailyTasksEmployeeFilter");
  if (activityEmployee) activityEmployee.value = "";
  if (activityType) activityType.value = "";
  if (tasksEmployee) tasksEmployee.value = "";
  dailyActivityReportRequested = false;
  dailyTasksReportRequested = false;
  loadDailyPerformanceReport(true);
}

function exportDailyPerformanceCsv() {
  if (!dailyPerformanceSnapshot) return;

  const filter = document.getElementById(
    "dailyPerformanceRepresentativeFilter"
  )?.value || "";

  const report = filter
    ? {
        ...dailyPerformanceSnapshot,
        rows: dailyPerformanceFilteredRows()
      }
    : dailyPerformanceSnapshot;

  downloadTextFile(
    `petatoe-daily-performance-${report.workDate}.csv`,
    window.DailyPerformanceService.toCsv(report),
    "text/csv;charset=utf-8"
  );
}

function dailyPerformancePdfEscape(value) {
  return String(value ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#039;");
}

function dailyPerformancePdfClone() {
  const source = document.getElementById("dailyPerformanceReportView");
  if (!source) throw new Error(l1T('dailyPerformance.export.contentUnavailable'));

  const clone = source.cloneNode(true);
  clone.classList.remove("hidden");
  clone.removeAttribute("id");

  clone.querySelectorAll(
    ".daily-performance-header, .daily-performance-filters, #dailyPerformanceStatus, button, .daily-report-show-btn"
  ).forEach(element => element.remove());

  clone.querySelectorAll("select, input").forEach(control => {
    const replacement = document.createElement("span");
    replacement.className = "pdf-control-value";
    replacement.textContent = control.tagName === "SELECT"
      ? control.options?.[control.selectedIndex]?.textContent || "—"
      : control.value || "—";
    control.replaceWith(replacement);
  });

  clone.querySelectorAll(".hidden").forEach(element => element.remove());
  clone.querySelectorAll(".empty-state").forEach(element => {
    if (!element.textContent?.trim()) element.remove();
  });

  return clone.innerHTML;
}

function exportDailyPerformancePdf() {
  if (!dailyPerformanceSnapshot) {
    showDataStatus(
      "dailyPerformanceStatus",
      l1T('dailyPerformance.export.loadFirst'),
      "error"
    );
    return;
  }

  const popup = window.open("", "_blank");
  if (!popup) {
    alert(l1T('dailyPerformance.export.popupRequired'));
    return;
  }

  const selectedDate = document.getElementById("dailyPerformanceDate")?.value
    || dailyPerformanceSnapshot.workDate
    || dailyLocalDate();
  const employeeSelect = document.getElementById("dailyPerformanceRepresentativeFilter");
  const employeeLabel = employeeSelect?.options?.[employeeSelect.selectedIndex]?.textContent
    || l1T('dailyPerformance.filter.allEmployees');
  const generatedAt = new Date().toLocaleString(l1Locale(), {
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit"
  });
  const logoUrl = new URL("assets/images/kyum-header-logo.png", document.baseURI).href;
  const reportHtml = dailyPerformancePdfClone();

  popup.document.open();
  popup.document.write(`<!doctype html>
<html lang="${window.PetatoeLocalization?.effectiveLanguage?.() === "en" ? "en" : "ar"}" dir="${window.PetatoeLocalization?.effectiveLanguage?.() === "en" ? "ltr" : "rtl"}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${dailyPerformancePdfEscape(l1T("dailyPerformance.export.pdfTitle"))} - ${dailyPerformancePdfEscape(selectedDate)}</title>
<style>
@page{size:A4 landscape;margin:11mm 10mm 13mm}
*{box-sizing:border-box}
html,body{margin:0;padding:0;background:#fff;color:#111827;font-family:Tahoma,Arial,sans-serif;direction:${window.PetatoeLocalization?.effectiveLanguage?.() === "en" ? "ltr" : "rtl"}}
body{font-size:11px;line-height:1.55;-webkit-print-color-adjust:exact;print-color-adjust:exact}
.pdf-report-header{display:grid;grid-template-columns:170px 1fr 230px;align-items:center;gap:18px;padding:14px 18px;border:1px solid #0c3857;border-radius:18px;background:linear-gradient(135deg,#06192c,#0a3651);color:#fff;margin-bottom:14px;box-shadow:0 6px 18px rgba(2,19,35,.16)}
.pdf-report-header img{width:150px;max-height:72px;object-fit:contain;border-radius:10px}
.pdf-report-title{text-align:center}.pdf-report-title h1{font-size:26px;margin:0 0 4px}.pdf-report-title p{margin:0;color:#c9d8e5;font-size:12px}
.pdf-report-meta{font-size:10px;line-height:1.9;border-inline-start:1px solid rgba(255,255,255,.25);padding-inline-start:14px}.pdf-report-meta strong{color:#f4bd3c}
.pdf-report-body{width:100%}
.pdf-report-body>.view-section{display:block!important}
.daily-performance-manager-note,.daily-performance-kpis article,.panel{background:#fff!important;border:1px solid #d8e1ea!important;border-radius:12px!important;box-shadow:none!important;color:#111827!important}
.daily-performance-manager-note{display:flex;justify-content:space-between;align-items:flex-start;padding:12px 14px;margin:0 0 12px;border-right:4px solid #16a3d8!important}
.daily-performance-manager-note span,.daily-performance-manager-note small,.panel p{color:#667085!important}
.daily-performance-manager-note strong{display:block;font-size:14px;margin:3px 0}.daily-performance-manager-note p{margin:0}
.daily-performance-kpis{display:grid!important;grid-template-columns:repeat(6,minmax(0,1fr))!important;gap:8px!important;margin:0 0 12px!important}
.daily-performance-kpis article{padding:10px!important;min-height:74px!important;break-inside:avoid}.daily-performance-kpis span{display:block;color:#667085!important;font-size:9px}.daily-performance-kpis strong{display:block;font-size:19px;margin:5px 0}.daily-performance-kpis small{color:#667085!important;font-size:8px}.daily-performance-kpis .attention{border-right:4px solid #e11d48!important}
.panel{padding:12px!important;margin:0 0 12px!important;break-inside:auto}.panel-header{display:flex;justify-content:space-between;align-items:flex-start;margin:0 0 9px;padding:0 0 7px;border-bottom:1px solid #e5e7eb}.panel-header h3{font-size:14px;margin:0}.panel-header p{margin:2px 0 0;font-size:9px}
.daily-performance-leaderboard{display:grid!important;grid-template-columns:repeat(3,minmax(0,1fr))!important;gap:7px!important}.daily-performance-leaderboard>*{break-inside:avoid;background:#f8fafc!important;border:1px solid #dde5ed!important;border-radius:9px!important;padding:8px!important}
.table-wrap{overflow:visible!important;width:100%!important}
table{width:100%!important;border-collapse:collapse!important;table-layout:auto!important;min-width:0!important;background:#fff!important}thead{display:table-header-group}tfoot{display:table-footer-group}tr{break-inside:avoid;page-break-inside:avoid}th,td{border:1px solid #dbe3ea!important;padding:5px 6px!important;text-align:${window.PetatoeLocalization?.effectiveLanguage?.() === "en" ? "left" : "right"}!important;vertical-align:middle!important;color:#111827!important;font-size:8.2px!important;white-space:normal!important}th{background:#eaf1f6!important;font-weight:700!important;color:#0b2940!important}
.daily-activity-timeline{display:grid!important;grid-template-columns:repeat(2,minmax(0,1fr))!important;gap:7px!important}.daily-activity-timeline>*{break-inside:avoid;border:1px solid #dbe3ea!important;border-radius:8px!important;background:#f8fafc!important;padding:8px!important}
.daily-activity-filters,.daily-performance-detail-controls,.daily-tasks-report-controls{display:none!important}
.pdf-control-value{display:inline-block;padding:3px 7px;border:1px solid #dbe3ea;border-radius:6px;background:#f8fafc}
.badge,.status-badge{border:1px solid #cbd5e1!important;background:#f8fafc!important;color:#111827!important}
.pdf-report-footer{display:flex;justify-content:space-between;align-items:center;margin-top:10px;padding-top:7px;border-top:1px solid #cbd5e1;color:#64748b;font-size:8px}
@media print{.panel{page-break-inside:auto}.daily-performance-manager-note,.daily-performance-kpis article,.daily-performance-leaderboard>*{page-break-inside:avoid}}
</style>
</head>
<body>
<header class="pdf-report-header">
  <img src="${dailyPerformancePdfEscape(logoUrl)}" alt="KYUM">
  <div class="pdf-report-title"><h1>${dailyPerformancePdfEscape(l1T("dailyPerformance.export.pdfTitle"))}</h1><p>${dailyPerformancePdfEscape(l1T("dailyPerformance.export.pdfSubtitle"))}</p></div>
  <div class="pdf-report-meta">
    <div><strong>${dailyPerformancePdfEscape(l1T("dailyPerformance.export.reportDate"))}:</strong> ${dailyPerformancePdfEscape(selectedDate)}</div>
    <div><strong>${dailyPerformancePdfEscape(l1T("dailyPerformance.export.employeeRepresentative"))}:</strong> ${dailyPerformancePdfEscape(employeeLabel)}</div>
    <div><strong>${dailyPerformancePdfEscape(l1T("dailyPerformance.export.exportedAt"))}:</strong> ${dailyPerformancePdfEscape(generatedAt)}</div>
  </div>
</header>
<main class="pdf-report-body">${reportHtml}</main>
<footer class="pdf-report-footer"><span>${dailyPerformancePdfEscape(l1T("dailyPerformance.export.footer"))}</span><span>${dailyPerformancePdfEscape(l1T("dailyPerformance.export.printCopy"))}</span></footer>
<script>window.addEventListener("load",()=>setTimeout(()=>window.print(),350));<\/script>
</body>
</html>`);
  popup.document.close();
}


async function createDailyPerformancePdfFile() {
  if (!dailyPerformanceSnapshot) {
    throw new Error(l1T('dailyPerformance.export.loadFirstPrepare'));
  }
  if (!window.html2canvas || !window.jspdf?.jsPDF) {
    throw new Error(l1T('shared.export.pdfToolsMissing'));
  }

  const source = document.getElementById("dailyPerformanceReportView");
  if (!source) throw new Error(l1T('dailyPerformance.export.contentUnavailable'));

  const selectedDate = document.getElementById("dailyPerformanceDate")?.value
    || dailyPerformanceSnapshot.workDate
    || dailyLocalDate();
  const employeeSelect = document.getElementById("dailyPerformanceRepresentativeFilter");
  const employeeLabel = employeeSelect?.options?.[employeeSelect.selectedIndex]?.textContent
    || l1T('dailyPerformance.filter.allEmployees');

  const host = document.createElement("section");
  const pdfDir = window.PetatoeLocalization?.effectiveLanguage?.() === "en" ? "ltr" : "rtl";
  host.setAttribute("dir", pdfDir);
  host.style.cssText = "position:fixed;left:-20000px;top:0;width:1400px;background:#fff;color:#111827;padding:28px;font-family:Tahoma,Arial,sans-serif;z-index:-1";
  host.innerHTML = `
    <header style="display:grid;grid-template-columns:180px 1fr 290px;align-items:center;gap:20px;padding:18px 22px;border-radius:20px;background:linear-gradient(135deg,#06192c,#0a3651);color:#fff;margin-bottom:18px">
      <img src="assets/images/kyum-header-logo.png" alt="KYUM" style="width:165px;max-height:78px;object-fit:contain;border-radius:12px">
      <div style="text-align:center"><h1 style="margin:0 0 6px;font-size:30px">${dailyPerformancePdfEscape(l1T("dailyPerformance.export.pdfTitle"))}</h1><p style="margin:0;color:#d5e3ee;font-size:15px">${dailyPerformancePdfEscape(l1T("dailyPerformance.export.pdfSubtitle"))}</p></div>
      <div style="font-size:13px;line-height:2;border-inline-start:1px solid rgba(255,255,255,.25);padding-inline-start:18px">
        <div><strong style="color:#f4bd3c">${dailyPerformancePdfEscape(l1T("dailyPerformance.export.reportDate"))}:</strong> ${dailyPerformancePdfEscape(selectedDate)}</div>
        <div><strong style="color:#f4bd3c">${dailyPerformancePdfEscape(l1T("dailyPerformance.export.employeeRepresentative"))}:</strong> ${dailyPerformancePdfEscape(employeeLabel)}</div>
      </div>
    </header>
  `;

  const clone = source.cloneNode(true);
  clone.classList.remove("hidden");
  clone.removeAttribute("id");
  clone.querySelectorAll(".daily-performance-header, .daily-performance-filters, #dailyPerformanceStatus, button, .daily-report-show-btn").forEach(el => el.remove());
  clone.querySelectorAll("select, input").forEach(control => {
    const replacement = document.createElement("span");
    replacement.textContent = control.tagName === "SELECT"
      ? control.options?.[control.selectedIndex]?.textContent || "—"
      : control.value || "—";
    replacement.style.cssText = "display:inline-block;padding:5px 9px;border:1px solid #dbe3ea;border-radius:7px;background:#f8fafc";
    control.replaceWith(replacement);
  });
  clone.querySelectorAll(".hidden").forEach(el => el.remove());
  clone.style.cssText = "display:block!important;width:100%!important;background:#fff!important;color:#111827!important";
  host.appendChild(clone);
  document.body.appendChild(host);

  try {
    const canvas = await window.html2canvas(host, {
      scale: 1.35,
      useCORS: true,
      backgroundColor: "#ffffff",
      logging: false,
      windowWidth: 1400,
      scrollX: 0,
      scrollY: 0
    });
    const { jsPDF } = window.jspdf;
    const pdf = new jsPDF({ orientation: "landscape", unit: "mm", format: "a4", compress: true });
    const pageWidth = pdf.internal.pageSize.getWidth();
    const pageHeight = pdf.internal.pageSize.getHeight();
    const margin = 6;
    const imageWidth = pageWidth - margin * 2;
    const imageHeight = canvas.height * imageWidth / canvas.width;
    const usableHeight = pageHeight - margin * 2;
    let offset = 0;
    const imageData = canvas.toDataURL("image/jpeg", 0.93);
    while (offset < imageHeight) {
      if (offset > 0) pdf.addPage();
      pdf.addImage(imageData, "JPEG", margin, margin - offset, imageWidth, imageHeight, undefined, "FAST");
      offset += usableHeight;
    }
    const fileName = `kyum-daily-performance-${selectedDate}.pdf`;
    const blob = pdf.output("blob");
    return new File([blob], fileName, { type: "application/pdf" });
  } finally {
    host.remove();
  }
}

function downloadDailyPerformancePdfFile(file) {
  const url = URL.createObjectURL(file);
  const link = document.createElement("a");
  link.href = url;
  link.download = file.name;
  document.body.appendChild(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}

async function sendDailyPerformanceWhatsappPdf(event) {
  const button = event?.currentTarget || document.getElementById("sendDailyPerformanceWhatsappPdfBtn");
  const originalText = button?.textContent || l1T('dailyPerformance.export.shareWhatsapp');
  if (button?.disabled) return;
  if (button) { button.disabled = true; button.textContent = l1T('shared.export.preparingPdf'); }

  try {
    const file = await createDailyPerformancePdfFile();
    const selectedDate = document.getElementById("dailyPerformanceDate")?.value
      || dailyPerformanceSnapshot?.workDate
      || dailyLocalDate();
    const message = l1T('dailyPerformance.export.whatsappMessage',{date:selectedDate});
    const shareData = { title: l1T('dailyPerformance.export.shareTitle',{date:selectedDate}), text: message, files: [file] };

    if (navigator.share && (!navigator.canShare || navigator.canShare(shareData))) {
      if (button) button.textContent = l1T('shared.export.reportReady');
      await navigator.share(shareData);
    } else {
      downloadDailyPerformancePdfFile(file);
      if (button) button.textContent = l1T('shared.export.reportReady');
      const whatsappUrl = `https://wa.me/?text=${encodeURIComponent(message + '\n' + l1T('shared.export.pdfDownloadedAttach'))}`;
      window.open(whatsappUrl, "_blank", "noopener,noreferrer");
      showDataStatus('dailyPerformanceStatus',l1T('dailyPerformance.export.whatsappDownloaded'),'success');
    }
  } catch (error) {
    if (error?.name !== "AbortError") {
      console.error("Daily performance WhatsApp PDF error", error);
      showDataStatus("dailyPerformanceStatus", error?.message || l1T('dailyPerformance.export.shareError'), "error");
      if (button) button.textContent = l1T('shared.export.prepareFailed');
    }
  } finally {
    setTimeout(() => {
      if (button) { button.disabled = false; button.textContent = originalText; }
    }, 1200);
  }
}



function filteredReportControlLabel(id, fallback = null) {
  fallback = fallback ?? l1T('shared.export.all');
  const control = document.getElementById(id);
  if (!control) return fallback;
  if (control.tagName === "SELECT") return control.options?.[control.selectedIndex]?.textContent?.trim() || fallback;
  return control.value?.trim() || fallback;
}

function reportFileSafe(value) {
  return String(value || "report").replace(/[^\p{L}\p{N}_-]+/gu, "-").replace(/^-+|-+$/g, "") || "report";
}

async function createFilteredListPdfFile(config) {
  if (!window.html2canvas || !window.jspdf?.jsPDF) throw new Error(l1T('shared.export.pdfToolsMissing'));
  const rows = Array.isArray(config.rows) ? config.rows : [];
  const generatedAt = new Intl.DateTimeFormat(l1Locale(), { dateStyle: "medium", timeStyle: "short", timeZone: "Asia/Riyadh" }).format(new Date());
  const host = document.createElement("section");
  const pdfDir = window.PetatoeLocalization?.effectiveLanguage?.() === "en" ? "ltr" : "rtl";
  host.setAttribute("dir", pdfDir);
  host.style.cssText = "position:fixed;left:-20000px;top:0;width:1400px;background:#fff;color:#111827;padding:28px;font-family:Tahoma,Arial,sans-serif;z-index:-1";
  const meta = (config.filters || []).map(([label,value]) => `<div><strong style="color:#f4bd3c">${dailyPerformancePdfEscape(label)}:</strong> ${dailyPerformancePdfEscape(value || l1T('shared.export.all'))}</div>`).join("");
  const head = config.columns.map(col => `<th>${dailyPerformancePdfEscape(col.label)}</th>`).join("");
  const body = rows.length ? rows.map(row => `<tr>${config.columns.map(col => `<td>${dailyPerformancePdfEscape(typeof col.value === "function" ? col.value(row) : row?.[col.value] ?? "—")}</td>`).join("")}</tr>`).join("") : `<tr><td colspan="${config.columns.length}" style="padding:30px;text-align:center">${dailyPerformancePdfEscape(l1T('shared.export.noMatchingData'))}</td></tr>`;
  host.innerHTML = `
    <header style="display:grid;grid-template-columns:180px 1fr 360px;align-items:center;gap:20px;padding:18px 22px;border-radius:20px;background:linear-gradient(135deg,#06192c,#0a3651);color:#fff;margin-bottom:18px">
      <img src="assets/images/kyum-header-logo.png" alt="KYUM" style="width:165px;max-height:78px;object-fit:contain;border-radius:12px">
      <div style="text-align:center"><h1 style="margin:0 0 6px;font-size:30px">${dailyPerformancePdfEscape(config.title)}</h1><p style="margin:0;color:#d5e3ee;font-size:15px">${dailyPerformancePdfEscape(config.subtitle)}</p></div>
      <div style="font-size:12px;line-height:1.9;border-right:1px solid rgba(255,255,255,.25);padding-right:18px">${meta}<div><strong style="color:#f4bd3c">${dailyPerformancePdfEscape(l1T("shared.export.resultCount"))}:</strong> ${rows.length}</div><div><strong style="color:#f4bd3c">${dailyPerformancePdfEscape(l1T("shared.export.exportedAt"))}:</strong> ${dailyPerformancePdfEscape(generatedAt)}</div></div>
    </header>
    <table style="width:100%;border-collapse:collapse;table-layout:auto;background:#fff">
      <thead><tr>${head}</tr></thead><tbody>${body}</tbody>
    </table>`;
  const pdfTextAlign = pdfDir === "rtl" ? "right" : "left";
  host.querySelectorAll("th").forEach(el => el.style.cssText=`border:1px solid #cbd5e1;padding:9px 7px;background:#1f5cae;color:#fff;font-size:12px;text-align:${pdfTextAlign}`);
  host.querySelectorAll("td").forEach(el => el.style.cssText=`border:1px solid #dbe3ea;padding:8px 7px;color:#111827;font-size:11px;text-align:${pdfTextAlign};vertical-align:top;white-space:normal`);
  document.body.appendChild(host);
  try {
    const canvas = await window.html2canvas(host,{scale:1.25,useCORS:true,backgroundColor:"#ffffff",logging:false,windowWidth:1400,scrollX:0,scrollY:0});
    const { jsPDF } = window.jspdf;
    const pdf = new jsPDF({orientation:"landscape",unit:"mm",format:"a4",compress:true});
    const pw=pdf.internal.pageSize.getWidth(), ph=pdf.internal.pageSize.getHeight(), margin=6;
    const iw=pw-margin*2, ih=canvas.height*iw/canvas.width, usable=ph-margin*2;
    const data=canvas.toDataURL("image/jpeg",0.93); let offset=0;
    while(offset<ih){ if(offset>0) pdf.addPage(); pdf.addImage(data,"JPEG",margin,margin-offset,iw,ih,undefined,"FAST"); offset+=usable; }
    return new File([pdf.output("blob")],`${config.fileName}.pdf`,{type:"application/pdf"});
  } finally { host.remove(); }
}

function followupReportConfig() {
  const rows = filteredFollowups();
  return {
    title:l1T("followups.export.title"),
    subtitle:l1T("followups.export.subtitle"),
    fileName:`kyum-followups-${new Date().toISOString().slice(0,10)}`,
    rows,
    filters:[
      [l1T("shared.export.search"), filteredReportControlLabel("followupSearch",l1T("shared.export.noSearch"))],
      [l1T("shared.export.status"), filteredReportControlLabel("followupStatusFilter")],
      [l1T("shared.export.representative"), filteredReportControlLabel("followupRepFilter")]
    ],
    columns:[
      {label:l1T("shared.export.customer"),value:r=>customerById(r.customerId)?.name || r.customerName || "—"},
      {label:l1T("shared.export.customerPhone"),value:r=>customerById(r.customerId)?.phone || r.customerPhone || "—"},
      {label:l1T("followups.export.contactDate"),value:r=>formatDate(r.contactDate)},
      {label:l1T("followups.export.method"),value:r=>r.method ? followupMethodLabel(r.method) : "—"},
      {label:l1T("shared.export.representative"),value:r=>r.representative || "—"},
      {label:l1T("followups.export.result"),value:r=>r.result ? followupResultLabel(r.result) : "—"},
      {label:l1T("followups.export.contract"),value:r=>r.quotationNumber || "—"},
      {label:l1T("followups.export.nextFollowup"),value:r=>formatDate(r.nextFollowupDate)},
      {label:l1T("shared.export.status"),value:r=>statusLabel(followupStatus(r))}
    ]
  };
}

function quotationReportConfig() {
  const rows = filteredQuotations();
  return {
    title:l1T("contracts.export.title"),
    subtitle:l1T("contracts.export.subtitle"),
    fileName:`kyum-quotations-${new Date().toISOString().slice(0,10)}`,
    rows,
    filters:[
      [l1T("shared.export.search"), filteredReportControlLabel("quotationSearch",l1T("shared.export.noSearch"))],
      [l1T("shared.export.status"), filteredReportControlLabel("quotationStatusFilter")],
      [l1T("contracts.export.workflowStatus"), filteredReportControlLabel("quotationWorkflowFilter")],
      [l1T("shared.export.representative"), filteredReportControlLabel("quotationRepFilter")]
    ],
    columns:[
      {label:l1T("contracts.export.number"),value:r=>r.code || "—"},
      {label:l1T("contracts.export.customerOrderNumber"),value:r=>r.customerOrderNumber || "—"},
      {label:l1T("shared.export.customer"),value:r=>customerById(r.customerId)?.name || r.customerName || "—"},
      {label:l1T("shared.export.customerPhone"),value:r=>customerById(r.customerId)?.phone || r.customerPhone || "—"},
      {label:l1T("shared.export.representative"),value:r=>r.representative || "—"},
      {label:l1T("contracts.export.date"),value:r=>formatDate(r.quotationDate)},
      {label:l1T("shared.export.value"),value:r=>formatCurrency(r.amount)},
      {label:l1T("shared.export.status"),value:r=>r.status ? quotationStatusLabel(r.status) : "—"},
      {label:l1T("contracts.export.expiryDate"),value:r=>formatDate(r.expiryDate)},
      {label:l1T("contracts.export.rejectionReason"),value:r=>r.rejectionReason || "—"}
    ]
  };
}

async function runFilteredListPdf(button, configFactory, share) {
  const original=button?.textContent||(share?l1T('shared.export.shareWhatsappPdf'):l1T('shared.export.exportPdf'));
  if (button?.disabled) return;
  try {
    if(button){button.disabled=true;button.textContent=l1T("shared.export.preparingPdf");}
    const config=configFactory();
    const file=await createFilteredListPdfFile(config);
    if(share){
      const message=l1T('shared.export.filteredWhatsappMessage',{title:config.title,count:config.rows.length});
      const shareData={title:config.title,text:message,files:[file]};
      if(navigator.share && (!navigator.canShare || navigator.canShare(shareData))){ if(button) button.textContent=l1T("shared.export.reportReady"); await navigator.share(shareData); }
      else { downloadDailyPerformancePdfFile(file); window.open(`https://wa.me/?text=${encodeURIComponent(message+'\n'+l1T('shared.export.pdfDownloadedAttach'))}`,"_blank","noopener,noreferrer"); }
    } else {
      downloadDailyPerformancePdfFile(file);
    }
    if(button)button.textContent=l1T("shared.export.ready");
  } catch(error){
    if(error?.name!=="AbortError") alert(error?.message||l1T('shared.export.prepareError'));
  } finally { setTimeout(()=>{if(button){button.disabled=false;button.textContent=original;}},1200); }
}

async function createDailyActivityPdfFile() {
  if (!dailyActivitySnapshot) throw new Error(l1T('dailyPerformance.export.activity.loadFirst'));
  const employeeSelect = document.getElementById("dailyActivityEmployeeFilter");
  const employeeValue = employeeSelect?.value || "";
  if (!dailyActivityReportRequested || !employeeValue) throw new Error(l1T('dailyPerformance.export.activity.selectEmployeeFirst'));
  if (!window.html2canvas || !window.jspdf?.jsPDF) throw new Error(l1T('shared.export.pdfToolsMissing'));

  const events = filteredDailyActivityTimeline();
  const typeSelect = document.getElementById("dailyActivityTypeFilter");
  const selectedDate = document.getElementById("dailyPerformanceDate")?.value || dailyPerformanceSnapshot?.workDate || dailyLocalDate();
  const employeeLabel = employeeSelect?.options?.[employeeSelect.selectedIndex]?.textContent || l1T('dailyPerformance.export.employee');
  const typeLabel = typeSelect?.options?.[typeSelect.selectedIndex]?.textContent || l1T('dailyPerformance.export.activity.allTypes');

  const host = document.createElement("section");
  const pdfDir = window.PetatoeLocalization?.effectiveLanguage?.() === "en" ? "ltr" : "rtl";
  host.setAttribute("dir", pdfDir);
  host.style.cssText = "position:fixed;left:-20000px;top:0;width:1200px;background:#fff;color:#111827;padding:28px;font-family:Tahoma,Arial,sans-serif;z-index:-1";
  host.innerHTML = `
    <header style="display:grid;grid-template-columns:160px 1fr 300px;align-items:center;gap:20px;padding:18px 22px;border-radius:18px;background:linear-gradient(135deg,#06192c,#0a3651);color:#fff;margin-bottom:18px">
      <img src="assets/images/kyum-header-logo.png" alt="KYUM" style="width:150px;max-height:72px;object-fit:contain;border-radius:10px">
      <div style="text-align:center"><h1 style="margin:0 0 6px;font-size:28px">${dailyPerformancePdfEscape(l1T("dailyPerformance.export.activity.title"))}</h1><p style="margin:0;color:#d5e3ee">${dailyPerformancePdfEscape(l1T("dailyPerformance.export.activity.subtitle"))}</p></div>
      <div style="font-size:13px;line-height:2;border-inline-start:1px solid rgba(255,255,255,.25);padding-inline-start:18px">
        <div><strong style="color:#f4bd3c">${dailyPerformancePdfEscape(l1T("dailyPerformance.export.reportDate"))}:</strong> ${dailyPerformancePdfEscape(selectedDate)}</div>
        <div><strong style="color:#f4bd3c">${dailyPerformancePdfEscape(l1T("dailyPerformance.export.employee"))}:</strong> ${dailyPerformancePdfEscape(employeeLabel)}</div>
        <div><strong style="color:#f4bd3c">${dailyPerformancePdfEscape(l1T("dailyPerformance.export.activity.type"))}:</strong> ${dailyPerformancePdfEscape(typeLabel)}</div>
        <div><strong style="color:#f4bd3c">${dailyPerformancePdfEscape(l1T("dailyPerformance.export.activity.count"))}:</strong> ${events.length}</div>
      </div>
    </header>
    <main style="display:grid;gap:10px">
      ${events.length ? events.map(event => `
        <article style="display:grid;grid-template-columns:125px 1fr;gap:14px;border:1px solid #dbe3ea;border-radius:12px;padding:13px;background:#f8fafc;break-inside:avoid">
          <div style="border-inline-start:2px solid #2563eb;padding-inline-start:10px"><strong style="display:block;font-size:15px">${dailyPerformancePdfEscape(dailyActivityTime(event.createdAt))}</strong><span style="font-size:12px;color:#64748b">${dailyPerformancePdfEscape(dailyActivityTypeLabel(event.type))}</span></div>
          <div><strong style="display:block;font-size:15px;margin-bottom:5px">${dailyPerformancePdfEscape(event.title || l1T("dailyPerformance.export.activity.fallback"))}</strong><p style="margin:0 0 5px;line-height:1.8">${dailyPerformancePdfEscape(event.detail || "—")}</p><small style="color:#64748b">${dailyPerformancePdfEscape(l1T("dailyPerformance.export.activity.performedBy"))}: ${dailyPerformancePdfEscape(event.employeeName || employeeLabel)}</small></div>
        </article>`).join("") : `<div style="padding:30px;text-align:center">${dailyPerformancePdfEscape(l1T("dailyPerformance.export.activity.empty"))}</div>`}
    </main>`;
  document.body.appendChild(host);
  try {
    const canvas = await window.html2canvas(host,{scale:1.4,useCORS:true,backgroundColor:"#ffffff",logging:false,windowWidth:1200,scrollX:0,scrollY:0});
    const { jsPDF } = window.jspdf;
    const pdf = new jsPDF({orientation:"portrait",unit:"mm",format:"a4",compress:true});
    const pw=pdf.internal.pageSize.getWidth(), ph=pdf.internal.pageSize.getHeight(), margin=6;
    const iw=pw-margin*2, ih=canvas.height*iw/canvas.width, usable=ph-margin*2;
    const data=canvas.toDataURL("image/jpeg",0.94); let offset=0;
    while(offset<ih){ if(offset>0) pdf.addPage(); pdf.addImage(data,"JPEG",margin,margin-offset,iw,ih,undefined,"FAST"); offset+=usable; }
    const safeEmployee=String(employeeLabel).replace(/[^\p{L}\p{N}_-]+/gu,"-");
    return new File([pdf.output("blob")],`kyum-employee-timeline-${safeEmployee}-${selectedDate}.pdf`,{type:"application/pdf"});
  } finally { host.remove(); }
}

async function exportDailyActivityPdf(event) {
  const button=event?.currentTarget; const original=button?.textContent||l1T('dailyPerformance.export.activity.exportPdf');
  if(button?.disabled) return;
  try { if(button){button.disabled=true;button.textContent=l1T("shared.export.preparingPdf");} const file=await createDailyActivityPdfFile(); downloadDailyPerformancePdfFile(file); if(button) button.textContent=l1T("shared.export.exported"); }
  catch(error){ showDataStatus("dailyPerformanceStatus",error?.message||l1T('dailyPerformance.export.activity.exportError'),"error"); if(button) button.textContent=l1T("shared.export.exportFailed"); }
  finally { setTimeout(()=>{if(button){button.disabled=false;button.textContent=original;}},1200); }
}

async function sendDailyActivityWhatsappPdf(event) {
  const button=event?.currentTarget; const original=button?.textContent||l1T('dailyPerformance.export.activity.shareWhatsapp');
  if(button?.disabled) return;
  try {
    if(button){button.disabled=true;button.textContent=l1T("shared.export.preparingPdf");}
    const file=await createDailyActivityPdfFile();
    const date=document.getElementById("dailyPerformanceDate")?.value || dailyLocalDate();
    const employee=document.getElementById("dailyActivityEmployeeFilter");
    const name=employee?.options?.[employee.selectedIndex]?.textContent || l1T('dailyPerformance.export.employee');
    const message=l1T('dailyPerformance.export.activity.whatsappMessage',{name,date});
    const shareData={title:l1T('dailyPerformance.export.activity.shareTitle',{name,date}),text:message,files:[file]};
    if(navigator.share && (!navigator.canShare || navigator.canShare(shareData))){ if(button) button.textContent=l1T("shared.export.reportReady"); await navigator.share(shareData); }
    else { downloadDailyPerformancePdfFile(file); if(button) button.textContent=l1T("shared.export.reportReady"); window.open(`https://wa.me/?text=${encodeURIComponent(message+'\n'+l1T('shared.export.pdfDownloadedAttach'))}`,"_blank","noopener,noreferrer"); }
  } catch(error){ if(error?.name!=="AbortError") showDataStatus("dailyPerformanceStatus",error?.message||l1T('dailyPerformance.export.activity.shareError'),"error"); }
  finally { setTimeout(()=>{if(button){button.disabled=false;button.textContent=original;}},1200); }
}

async function logWhatsappBusinessActivity(anchor) {
  try {
    if (!anchor?.href || !/wa\.me|api\.whatsapp\.com/i.test(anchor.href)) return;
    const row=anchor.closest("tr,[data-customer-id],.customer-card,.daily-suggested-customer-card,.daily-suggested-row") || anchor.parentElement;
    const customerId=row?.dataset?.customerId || row?.querySelector?.("[data-customer-id]")?.dataset?.customerId || null;
    const candidate=row?.querySelector?.("strong,.customer-name,[data-customer-name]");
    const customerName=candidate?.dataset?.customerName || candidate?.textContent?.trim() || "عميل";
    const phone=(anchor.href.match(/wa\.me\/(\d+)/i)||[])[1] || "";
    await window.customerSupabase?.rpc?.("log_business_activity_event",{
      p_event_type:"whatsapp_open",p_section_key:"customers",p_action_key:"open_whatsapp",
      p_entity_type:"customers",p_entity_id:customerId?String(customerId):null,p_entity_display_name:customerName,
      p_customer_id:customerId||null,p_customer_name:customerName,p_request_number:null,p_quotation_number:null,p_invoice_number:null,
      p_details:{phone,source_label:document.querySelector(".view.active h1,.view.active h2")?.textContent?.trim()||"البرنامج",description:"تم فتح رابط واتساب بنجاح."}
    });
    window.KYUMOfflineReadCache?.invalidate?.(`daily-activity:${dailyLocalDate()}`);
  } catch(error){ console.warn("WhatsApp activity log skipped",error); }
}

document.addEventListener("click", event => {
  const link=event.target.closest('a[href*="wa.me"],a[href*="api.whatsapp.com"]');
  if(link) window.setTimeout(()=>logWhatsappBusinessActivity(link),0);
}, true);

function dailyLocalDate(value = new Date()) {
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) return "";
  return new Date(date.getTime() - date.getTimezoneOffset() * 60000)
    .toISOString().slice(0, 10);
}

function kyumDisplayDateLocale() {
  return l1Locale();
}

function dailyDateTime(value) {
  if (!value) return "—";
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? "—" : date.toLocaleString(kyumDisplayDateLocale(), {
    hour: "2-digit", minute: "2-digit", day: "2-digit", month: "2-digit", year: "numeric"
  });
}

function dailyScopedRows(rows) {
  return rows || [];
}

function dailyEmptyRow(columns, text) {
  return `<tr><td colspan="${columns}" class="empty-state">${escapeHtml(text)}</td></tr>`;
}

function dailyDaysOverdue(value) {
  const target = new Date(`${String(value).slice(0, 10)}T00:00:00`);
  const today = new Date(`${dailyLocalDate()}T00:00:00`);
  return Number.isNaN(target.getTime()) ? 0 : Math.max(0, Math.floor((today - target) / 86400000));
}

function dailyActivityStatus(session) {
  if (!session) return { key: "not_started", label: l1T("dailyPerformance.attendance.notStarted") };
  if (session.ended_at) return { key: "ended", label: l1T("dailyPerformance.attendance.ended") };

  const last = new Date(session.last_activity_at || session.first_activity_at);
  const idleMinutes = (Date.now() - last.getTime()) / 60000;

  if (idleMinutes <= 15) return { key: "active", label: l1T("dailyPerformance.attendance.active") };
  return { key: "inactive", label: l1T("dailyPerformance.attendance.inactive") };
}

function dailyActivityDuration(session) {
  if (!session?.first_activity_at) return "—";
  const start = new Date(session.first_activity_at);
  const end = new Date(
    session.ended_at || session.last_activity_at || session.first_activity_at
  );
  const minutes = Math.max(0, Math.round((end - start) / 60000));
  const hours = Math.floor(minutes / 60);
  const rest = minutes % 60;
  return hours ? l1T("dailyPerformance.attendance.hoursMinutes",{hours,minutes:rest}) : l1T("dailyPerformance.attendance.minutes",{minutes:rest});
}

function dailyActivityTime(value) {
  if (!value) return "—";
  return new Date(value).toLocaleTimeString("ar-SA-u-ca-gregory-nu-latn", {
    hour: "2-digit",
    minute: "2-digit"
  });
}

function dailyActivityTypeLabel(type) {
  return {
    session: l1T("dailyPerformance.activity.session"),
    customers: l1T("dailyPerformance.activity.customers"),
    followups: l1T("dailyPerformance.activity.followups"),
    quotations: l1T("dailyPerformance.activity.quotations"),
    installations: l1T("dailyPerformance.activity.installations"),
    invoices: l1T("dailyPerformance.activity.invoices"),
    daily_tasks: l1T("dailyPerformance.activity.tasks"),
    daily_alerts: l1T("dailyPerformance.activity.alerts"),
    users: l1T("dailyPerformance.activity.users"),
    reference_data: l1T("dailyPerformance.activity.reference"),
    other: l1T("dailyPerformance.activity.other")
  }[type] || type || l1T("dailyPerformance.activity.generic");
}

function timelineAllowedUserIds() {
  return new Set((employeeReportSettings || [])
    .filter(item => item.isActive !== false && item.includeInTimelineReport !== false)
    .map(item => item.userId));
}

function populateDailyActivityEmployees() {
  const select = document.getElementById("dailyActivityEmployeeFilter");
  if (!select || !dailyActivitySnapshot) return;

  const selected = select.value;
  const employees = new Map();

  const allowedUserIds = timelineAllowedUserIds();
  dailyActivitySnapshot.sessions.filter(session => !allowedUserIds.size || allowedUserIds.has(session.user_id)).forEach(session => {
    employees.set(
      `user:${session.user_id}`,
      session.user_profile?.full_name
        || session.representative?.full_name
        || l1T("dailyPerformance.activity.unknownEmployee")
    );
  });

  dailyActivitySnapshot.timeline.filter(event => !allowedUserIds.size || allowedUserIds.has(event.userId)).forEach(event => {
    if (event.userId) {
      employees.set(`user:${event.userId}`, event.employeeName || l1T("dailyPerformance.activity.unknownEmployee"));
    }
  });

  select.innerHTML = [
    `<option value="">${escapeHtml(l1T('dailyPerformance.filter.chooseEmployee'))}</option>`,
    ...[...employees.entries()]
      .sort((a, b) => a[1].localeCompare(b[1], "ar"))
      .map(([value, label]) =>
        `<option value="${escapeHtml(value)}">${escapeHtml(label)}</option>`
      )
  ].join("");

  if (employees.has(selected)) select.value = selected;
}

function filteredDailyActivityTimeline() {
  if (!dailyActivitySnapshot) return [];

  const employee = document.getElementById("dailyActivityEmployeeFilter")?.value || "";
  const type = document.getElementById("dailyActivityTypeFilter")?.value || "";

  const allowedUserIds = timelineAllowedUserIds();
  return dailyActivitySnapshot.timeline.filter(event => {
    const scopeMatches = !allowedUserIds.size || allowedUserIds.has(event.userId);
    const employeeMatches = !employee || employee === `user:${event.userId}`;
    const typeMatches = !type || event.type === type;
    return scopeMatches && employeeMatches && typeMatches;
  });
}

function renderDailyActivityTimeline() {
  const container = document.getElementById("dailyActivityTimeline");
  if (!container || !dailyActivitySnapshot) return;

  const employee = document.getElementById("dailyActivityEmployeeFilter")?.value || "";
  if (!dailyActivityReportRequested || !employee) {
    container.innerHTML = `<div class="empty-state">${escapeHtml(l1T('dailyPerformance.activity.chooseEmployee'))}</div>`;
    return;
  }

  const events = filteredDailyActivityTimeline();
  container.innerHTML = events.length
    ? events.map(event => `
      <article class="daily-activity-event type-${event.type}">
        <div class="daily-activity-event-time">
          <strong>${dailyActivityTime(event.createdAt)}</strong>
          <small>${escapeHtml(dailyActivityTypeLabel(event.type))}</small>
        </div>
        <div class="daily-activity-event-dot"></div>
        <div class="daily-activity-event-content">
          <div>
            <strong>${escapeHtml(event.title || l1T("dailyPerformance.activity.generic"))}</strong>
            <span>${escapeHtml(event.employeeName || l1T("dailyPerformance.activity.unknownEmployee"))}</span>
          </div>
          <p>${escapeHtml(String(event.detail || "—"))}</p>
        </div>
      </article>
    `).join("")
    : `<div class="empty-state">${escapeHtml(l1T('dailyPerformance.activity.empty'))}</div>`;
}

function renderDailyAttendance() {
  const body = document.getElementById("dailyAttendanceBody");
  if (!body || !dailyActivitySnapshot) return;

  const timeline = dailyActivitySnapshot.timeline;
  const sessions = dailyActivitySnapshot.sessions;

  const allowedUserIds = timelineAllowedUserIds();
  const visibleSessions = sessions.filter(session => !allowedUserIds.size || allowedUserIds.has(session.user_id));
  body.innerHTML = visibleSessions.length
    ? visibleSessions.map(session => {
        const userEvents = timeline.filter(event =>
          event.userId === session.user_id
        );
        const latest = userEvents[0];
        const status = dailyActivityStatus(session);

        return `
          <tr>
            <td>
              <strong>${escapeHtml(
                session.user_profile?.full_name
                || session.representative?.full_name
                || l1T("dailyPerformance.activity.unknownEmployee")
              )}</strong><br>
              <small>${escapeHtml(
                session.representative?.representative_code
                || session.user_profile?.role
                || "—"
              )}</small>
            </td>
            <td>${dailyActivityTime(session.first_activity_at)}</td>
            <td>${dailyActivityTime(session.last_activity_at)}</td>
            <td>${dailyActivityDuration(session)}</td>
            <td>${userEvents.length}</td>
            <td>${escapeHtml(latest?.title || "—")}</td>
            <td>
              <span class="daily-attendance-status ${status.key}">
                ${escapeHtml(status.label)}
              </span>
            </td>
          </tr>`;
      }).join("")
    : `<tr><td colspan="7" class="empty-state">${escapeHtml(l1T('dailyPerformance.attendance.empty'))}</td></tr>`;
}

async function loadDailyActivityReport() {
  if (dailyActivityLoading || !window.DailyActivityService) return;
  dailyActivityLoading = true;

  try {
    dailyActivitySnapshot = await window.DailyActivityService.load(
      dailyPerformanceSelectedDate(),
      { force: true }
    );
    populateDailyActivityEmployees();
    renderDailyAttendance();
    renderDailyActivityTimeline();
  } catch (error) {
    console.error("Daily activity report failed:", error);
    const body = document.getElementById("dailyAttendanceBody");
    if (body) {
      body.innerHTML = `<tr><td colspan="7" class="empty-state">${
        escapeHtml(error instanceof Error ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message) : l1T("dailyPerformance.activity.error"))
      }</td></tr>`;
    }
  } finally {
    dailyActivityLoading = false;
  }
}

async function renderCurrentDailySession() {
  if (!window.DailyActivityService) return;

  try {
    const session = await window.DailyActivityService.getCurrentSession();
    const status = dailyActivityStatus(session);

    document.getElementById("dailyCurrentSessionStatus").textContent =
      status.label;
    document.getElementById("dailyCurrentSessionStatus").className =
      `session-status-${status.key}`;
    document.getElementById("dailyCurrentSessionMeta").textContent =
      session
        ? l1T("dailyPerformance.activity.firstLast", {first:dailyActivityTime(session.first_activity_at),last:dailyActivityTime(session.last_activity_at)})
        : l1T("dailyPerformance.activity.noSession");

    document.getElementById("endDailyWorkBtn").disabled =
      !session || Boolean(session.ended_at);
  } catch (error) {
    document.getElementById("dailyCurrentSessionStatus").textContent =
      l1T("dailyPerformance.activity.loadSessionError");
  }
}

function dailyAlertSeverityLabel(value) {
  return {
    normal: l1T("dailyPerformance.alerts.normal"),
    important: l1T("dailyPerformance.alerts.important"),
    critical: l1T("dailyPerformance.alerts.critical")
  }[value] || value || "—";
}

function dailyAlertStatusLabel(value) {
  return {
    open: l1T("dailyPerformance.alerts.open"),
    in_progress: l1T("dailyPerformance.alerts.inProgress"),
    escalated: l1T("dailyPerformance.alerts.escalated"),
    closed: l1T("dailyPerformance.alerts.closed")
  }[value] || value || "—";
}

function canManageDailyAlerts() {
  return Boolean(
    window.CustomerPermissions?.canScreen?.("dailyAlertsManagement", "edit")
  );
}

function filteredDailyAlerts() {
  const status = document.getElementById("dailyAlertsStatusFilter")?.value || "";
  const representativeId = document.getElementById("dailyAlertsRepresentativeFilter")?.value || "";

  return dailyAlerts.filter(item => {
    const matchesStatus = !status || item.status === status;
    const matchesRepresentative = !representativeId || item.representative_id === representativeId;
    return matchesStatus && matchesRepresentative;
  });
}

function renderDailyAlerts() {
  const list = document.getElementById("dailyAlertsList");
  if (!list) return;

  document.getElementById("dailyAlertsOpenCount").textContent =
    dailyAlerts.filter(item => item.status === "open").length;
  document.getElementById("dailyAlertsInProgressCount").textContent =
    dailyAlerts.filter(item => item.status === "in_progress").length;
  document.getElementById("dailyAlertsEscalatedCount").textContent =
    dailyAlerts.filter(item => item.status === "escalated").length;
  document.getElementById("dailyAlertsCriticalCount").textContent =
    dailyAlerts.filter(item => item.severity === "critical" && item.status !== "closed").length;

  const rows = filteredDailyAlerts();
  const canManage = canManageDailyAlerts();

  list.innerHTML = rows.length
    ? rows.map(alert => {
        const employee = alert.user_profile?.full_name
          || alert.representative?.full_name
          || l1T("dailyPerformance.activity.unknownEmployee");

        return `
          <article class="daily-alert-card severity-${alert.severity} status-${alert.status}">
            <div class="daily-alert-card-head">
              <div>
                <span class="daily-alert-severity">${escapeHtml(dailyAlertSeverityLabel(alert.severity))}</span>
                <strong>${escapeHtml(alert.title || l1T("dailyPerformance.alerts.actionGeneric"))}</strong>
                <small>${escapeHtml(employee)} · ${dailyDateTime(alert.created_at)}</small>
              </div>
              <span class="daily-alert-status">${escapeHtml(dailyAlertStatusLabel(alert.status))}</span>
            </div>
            <p>${escapeHtml(alert.details || "—")}</p>
            ${alert.supervisor_note ? `<div class="daily-alert-note"><b>${escapeHtml(l1T("dailyPerformance.alerts.noteLabel"))}</b> ${escapeHtml(alert.supervisor_note)}</div>` : ""}
            ${canManage ? `
              <div class="daily-alert-card-actions">
                ${alert.status === "open" ? `<button type="button" class="secondary-btn compact-btn" data-alert-action="start" data-alert-id="${alert.id}">${escapeHtml(l1T("dailyPerformance.alerts.start"))}</button>` : ""}
                ${alert.status !== "escalated" && alert.status !== "closed" ? `<button type="button" class="warning-btn compact-btn" data-alert-action="escalate" data-alert-id="${alert.id}">${escapeHtml(l1T("dailyPerformance.alerts.escalate"))}</button>` : ""}
                ${alert.status !== "closed" ? `<button type="button" class="primary-btn compact-btn" data-alert-action="close" data-alert-id="${alert.id}">${escapeHtml(l1T("dailyPerformance.alerts.close"))}</button>` : `<button type="button" class="secondary-btn compact-btn" data-alert-action="reopen" data-alert-id="${alert.id}">${escapeHtml(l1T("dailyPerformance.alerts.reopen"))}</button>`}
              </div>
            ` : ""}
          </article>`;
      }).join("")
    : `<div class="empty-state">${escapeHtml(l1T('dailyPerformance.alerts.empty'))}</div>`;
}

async function loadDailyAlerts(forceSync = false) {
  if (dailyAlertsLoading || !window.DailyAlertsService) return;
  dailyAlertsLoading = true;

  showDataStatus("dailyAlertsStatus", l1T("dailyPerformance.alerts.loading"), "info");
  try {
    if (forceSync) {
      await window.DailyAlertsService.sync(undefined, { force: true });
    }
    dailyAlerts = await window.DailyAlertsService.list();
    renderDailyAlerts();
    showDataStatus("dailyAlertsStatus", "");
  } catch (error) {
    showDataStatus(
      "dailyAlertsStatus",
      error instanceof Error ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message) : l1T("dailyPerformance.alerts.loadError"),
      "error"
    );
  } finally {
    dailyAlertsLoading = false;
  }
}

function openDailyAlertAction(alertId, actionType) {
  dailyAlertPendingAction = { alertId, actionType };
  const titles = {
    start: l1T("dailyPerformance.alerts.actionStart"),
    escalate: l1T("dailyPerformance.alerts.actionEscalate"),
    close: l1T("dailyPerformance.alerts.actionClose"),
    reopen: l1T("dailyPerformance.alerts.actionReopen")
  };
  document.getElementById("dailyAlertActionTitle").textContent =
    titles[actionType] || l1T("dailyPerformance.alerts.actionGeneric");
  document.getElementById("dailyAlertActionId").value = alertId;
  document.getElementById("dailyAlertActionType").value = actionType;
  document.getElementById("dailyAlertActionNote").value = "";
  document.getElementById("dailyAlertActionDialog").showModal();
}

function closeDailyAlertActionDialog() {
  dailyAlertPendingAction = null;
  document.getElementById("dailyAlertActionDialog").close();
}

function renderDailyAlertsReport() {
  const body = document.getElementById("dailyAlertsReportBody");
  if (!body || !dailyPerformanceSnapshot) return;

  const rows = dailyPerformanceFilteredRows();
  const alerts = dailyPerformanceSnapshot.alerts || [];

  body.innerHTML = rows.length
    ? rows.map(employee => {
        const employeeAlerts = alerts.filter(alert =>
          (employee.userId && alert.user_id === employee.userId)
          || (
            employee.representativeId
            && alert.representative_id === employee.representativeId
          )
        );

        const byStatus = status =>
          employeeAlerts.filter(alert => alert.status === status).length;

        const resolved = employeeAlerts.filter(alert =>
          alert.status === "closed" && alert.resolved_at && alert.created_at
        );
        const averageMinutes = resolved.length
          ? Math.round(
              resolved.reduce((sum, alert) =>
                sum + (
                  new Date(alert.resolved_at).getTime()
                  - new Date(alert.created_at).getTime()
                ) / 60000, 0
              ) / resolved.length
            )
          : 0;

        return `
          <tr>
            <td><strong>${escapeHtml(employee.name)}</strong></td>
            <td>${byStatus("open")}</td>
            <td>${byStatus("in_progress")}</td>
            <td>${byStatus("escalated")}</td>
            <td>${byStatus("closed")}</td>
            <td>${employeeAlerts.filter(alert => alert.severity === "critical").length}</td>
            <td>${averageMinutes ? l1T("dailyPerformance.alerts.minutes",{minutes:averageMinutes}) : "—"}</td>
          </tr>`;
      }).join("")
    : `<tr><td colspan="7" class="empty-state">${escapeHtml(l1T('dailyPerformance.alerts.reportEmpty'))}</td></tr>`;
}

function dailyTaskCanEdit(definition) {
  if (!definition?.permissionKey) return false;
  return Boolean(
    window.CustomerPermissions?.canScreen?.(definition.permissionKey, "edit")
  );
}

function dailyTaskCompletion(taskKey, today, profile) {
  return dailyTaskRecords.find(item =>
    item.taskKey === taskKey
    && item.workDate === today
    && item.userId === profile?.id
  );
}

function dailyTargetPercent(actual, target) {
  const safeTarget = Math.max(0, Number(target || 0));
  if (!safeTarget) return actual > 0 ? 100 : 0;
  return Math.min(100, Math.round(Number(actual || 0) / safeTarget * 100));
}

function renderDailyChecklist(today, profile) {
  const container = document.getElementById("dailyChecklist");
  if (!container) return;
  const personalSetting = currentEmployeeReportSetting();
  if (personalSetting?.requiresDailyTasks === false) {
    document.getElementById("dailyTasksCompletionRate").textContent = "—";
    document.getElementById("dailyTasksCompletionText").textContent = l1T("dailyOperations.task.notRequired");
    document.getElementById("dailyChecklistPermission").textContent = l1T("dailyOperations.task.notSubject");
    document.getElementById("dailyChecklistPermission").className = "daily-permission-badge readonly";
    container.innerHTML = `<div class="empty-state">${escapeHtml(l1T('dailyOperations.task.noneRequired'))}</div>`;
    return;
  }

  const completedCount = dailyTaskDefinitions.filter(definition =>
    Boolean(dailyTaskCompletion(definition.taskKey, today, profile)?.completed)
  ).length;

  document.getElementById("dailyTasksCompletionRate").textContent =
    `${dailyTaskDefinitions.length
      ? Math.round(completedCount / dailyTaskDefinitions.length * 100)
      : 0}%`;
  document.getElementById("dailyTasksCompletionText").textContent =
    l1T("dailyPerformance.kpi.completedOf",{completed:completedCount,total:dailyTaskDefinitions.length});

  const editableCount = dailyTaskDefinitions.filter(dailyTaskCanEdit).length;
  document.getElementById("dailyChecklistPermission").textContent =
    editableCount
      ? l1T("dailyOperations.task.editableCount",{count:editableCount})
      : l1T("dailyOperations.task.readOnly");
  document.getElementById("dailyChecklistPermission").className =
    `daily-permission-badge ${editableCount ? "allowed" : "readonly"}`;

  container.innerHTML = dailyTaskDefinitions.length
    ? dailyTaskDefinitions.map(definition => {
        const completion = dailyTaskCompletion(
          definition.taskKey,
          today,
          profile
        );
        const completed = Boolean(completion?.completed);
        const canEdit = dailyTaskCanEdit(definition);

        return `
          <label class="daily-task-item ${completed ? "completed" : ""} ${canEdit ? "" : "readonly"}"
                 data-daily-task="${escapeHtml(definition.taskKey)}">
            <input
              type="checkbox"
              data-daily-task-checkbox="${escapeHtml(definition.taskKey)}"
              ${completed ? "checked" : ""}
              ${canEdit ? "" : "disabled"}>
            <span class="daily-task-check" aria-hidden="true"></span>
            <div>
              <strong>${escapeHtml(completed ? l1T("dailyOperations.task.completedPrefix",{task:definition.taskName}) : definition.taskName)}</strong>
              <small>${
                completed
                  ? escapeHtml(l1T("dailyOperations.task.completedBy",{name:completion.userName || profile?.full_name || l1T("dailyOperations.task.currentUser"),time:dailyDateTime(completion.completedAt)}))
                  : escapeHtml(canEdit ? (definition.description || l1T("dailyOperations.task.markAfter")) : l1T("dailyOperations.task.permission"))
              }</small>
            </div>
            <b>${escapeHtml(completed ? l1T("dailyOperations.task.done") : l1T("dailyOperations.task.notDone"))}</b>
          </label>`;
      }).join("")
    : `<div class="empty-state">${escapeHtml(l1T('dailyOperations.task.noneActive'))}</div>`;
}

function currentEmployeeReportSetting() {
  const userId = window.CustomerAuth?.getState?.().user?.id;
  return employeeReportSettings.find(item => item.userId === userId) || null;
}

function renderDailyTargets(actuals) {
  const personal = currentEmployeeReportSetting();
  const targets = personal?.requiresTargets === false ? {
    customersTarget: 0, followupsTarget: 0, quotationsTarget: 0
  } : personal ? {
    customersTarget: personal.customersTarget,
    followupsTarget: personal.followupsTarget,
    quotationsTarget: personal.quotationsTarget
  } : dailyOperationTargets || {
    customersTarget: 0,
    followupsTarget: 0,
    quotationsTarget: 0
  };

  const rows = [
    ["Customers", actuals.customers, targets.customersTarget],
    ["Followups", actuals.followups, targets.followupsTarget],
    ["Quotations", actuals.quotations, targets.quotationsTarget]
  ];

  rows.forEach(([key, actual, target]) => {
    document.getElementById(`daily${key}TargetValue`).textContent =
      `${actual} / ${target}`;
    document.getElementById(`daily${key}TargetBar`).style.width =
      `${dailyTargetPercent(actual, target)}%`;
  });

  document.getElementById("dailyCustomersTargetText").textContent =
    l1T("dailyOperations.targets.target",{count:targets.customersTarget});
  document.getElementById("dailyFollowupsTargetText").textContent =
    l1T("dailyOperations.targets.target",{count:targets.followupsTarget});
  document.getElementById("dailyQuotationsTargetText").textContent =
    l1T("dailyOperations.targets.target",{count:targets.quotationsTarget});
}

window.getDailyWhatsAppTemplateMessage = () => String(dailyWhatsAppTemplate?.message_text || "").trim();
function dailyWhatsAppTemplateMessage() {
  return String(dailyWhatsAppTemplate?.message_text || "").trim();
}

function updateDailyWhatsAppTemplateStatus(message, type = "") {
  const node = document.getElementById("dailyWhatsAppTemplateStatus");
  if (!node) return;
  node.textContent = message || "";
  node.className = `daily-whatsapp-template-state${type ? ` is-${type}` : ""}`;
}

function renderDailyWhatsAppTemplate() {
  const message = document.getElementById("dailyWhatsAppTemplateMessage");
  const count = document.getElementById("dailyWhatsAppTemplateCount");
  const preview = document.getElementById("dailyWhatsAppTemplatePreview");
  const image = document.getElementById("dailyWhatsAppTemplatePreviewImage");
  const name = document.getElementById("dailyWhatsAppTemplateImageName");
  const remove = document.getElementById("dailyWhatsAppTemplateRemoveImageBtn");
  if (message && document.activeElement !== message) message.value = dailyWhatsAppTemplate.message_text || "";
  if (count) count.textContent = String((message?.value || dailyWhatsAppTemplate.message_text || "").length);

  const localFile = dailyWhatsAppTemplatePendingFile;
  const hasStored = Boolean(dailyWhatsAppTemplate.image_path) && !dailyWhatsAppTemplateRemoveImage;
  if (localFile && image) {
    image.src = URL.createObjectURL(localFile);
    if (name) name.textContent = localFile.name;
    preview?.classList.remove("hidden");
  } else if (hasStored && image) {
    if (dailyWhatsAppTemplatePreviewUrl) image.src = dailyWhatsAppTemplatePreviewUrl;
    else image.removeAttribute("src");
    image.alt = l1T("dailyOperations.whatsapp.savedImageAlt");
    if (name) name.textContent = dailyWhatsAppTemplate.image_name || l1T("dailyOperations.whatsapp.savedImage");
    preview?.classList.remove("hidden");
  } else {
    preview?.classList.add("hidden");
  }
  remove?.classList.toggle("hidden", !(localFile || hasStored));
}

async function loadDailyWhatsAppTemplate() {
  if (dailyWhatsAppTemplateLoading || !window.WhatsAppTemplateService) return;
  dailyWhatsAppTemplateLoading = true;
  updateDailyWhatsAppTemplateStatus(l1T("dailyOperations.whatsapp.loading"));
  try {
    dailyWhatsAppTemplate = await window.WhatsAppTemplateService.load();
    if (dailyWhatsAppTemplatePreviewUrl) URL.revokeObjectURL(dailyWhatsAppTemplatePreviewUrl);
    dailyWhatsAppTemplatePreviewUrl = "";
    if (dailyWhatsAppTemplate.image_path) {
      const storedFile = await window.WhatsAppTemplateService.downloadImage(dailyWhatsAppTemplate);
      if (storedFile) dailyWhatsAppTemplatePreviewUrl = URL.createObjectURL(storedFile);
    }
    dailyWhatsAppTemplatePendingFile = null;
    dailyWhatsAppTemplateRemoveImage = false;
    updateDailyWhatsAppTemplateStatus(l1T("dailyOperations.whatsapp.saved"), "success");
  } catch (error) {
    console.error("WhatsApp template load failed", error);
    updateDailyWhatsAppTemplateStatus(l1T("dailyOperations.whatsapp.loadError"), "error");
  } finally {
    dailyWhatsAppTemplateLoading = false;
    renderDailyWhatsAppTemplate();
  }
}

async function saveDailyWhatsAppTemplate() {
  const button = document.getElementById("dailyWhatsAppTemplateSaveBtn");
  const message = document.getElementById("dailyWhatsAppTemplateMessage")?.value || "";
  if (!window.WhatsAppTemplateService) return;
  if (button) button.disabled = true;
  updateDailyWhatsAppTemplateStatus(l1T("dailyOperations.whatsapp.saving"));
  try {
    dailyWhatsAppTemplate = await window.WhatsAppTemplateService.save({
      messageText: message,
      imageFile: dailyWhatsAppTemplatePendingFile,
      removeImage: dailyWhatsAppTemplateRemoveImage
    });
    dailyWhatsAppTemplatePendingFile = null;
    dailyWhatsAppTemplateRemoveImage = false;
    if (dailyWhatsAppTemplatePreviewUrl) URL.revokeObjectURL(dailyWhatsAppTemplatePreviewUrl);
    dailyWhatsAppTemplatePreviewUrl = "";
    if (dailyWhatsAppTemplate.image_path) {
      const storedFile = await window.WhatsAppTemplateService.downloadImage(dailyWhatsAppTemplate);
      if (storedFile) dailyWhatsAppTemplatePreviewUrl = URL.createObjectURL(storedFile);
    }
    updateDailyWhatsAppTemplateStatus(l1T("dailyOperations.whatsapp.savedSuccess"), "success");
    renderDailySuggestedCustomers();
  } catch (error) {
    console.error("WhatsApp template save failed", error);
    const code = error?.message || "";
    updateDailyWhatsAppTemplateStatus(
      code === "IMAGE_TOO_LARGE" ? l1T("dailyOperations.whatsapp.imageTooLarge")
        : code === "INVALID_IMAGE_TYPE" ? l1T("dailyOperations.whatsapp.invalidImage")
          : code === "MESSAGE_TOO_LONG" ? l1T("dailyOperations.whatsapp.messageTooLong")
            : l1T("dailyOperations.whatsapp.saveError"),
      "error"
    );
  } finally {
    if (button) button.disabled = false;
    renderDailyWhatsAppTemplate();
  }
}

function dailySuggestedCustomers() { return dailySuggestedSuggestionRows; }

function dailyWhatsAppNumber(phone) {
  const normalized = normalizePhone(phone);
  if (!normalized) return "";
  return normalized.startsWith("0")
    ? `966${normalized.slice(1)}`
    : normalized.replace(/^\+/, "");
}

function dailySuggestedProgressPercent(completed, target = 20) {
  return Math.max(0, Math.min(100, Math.round((Number(completed || 0) / target) * 100)));
}

function renderDailySuggestedProgress() {
  const progress=dailySuggestedSuggestionProgress || {}; const completed=Number(progress.completed||0); const overall=document.getElementById("dailySuggestedOverallProgress"); if(overall)overall.textContent=`${completed} / 20`;
}

async function loadDailySuggestedCustomers(force = false) {
  if (dailySuggestedSuggestionsLoading && !force) return;
  const service = window.DailySuggestionsService;
  if (!service?.load) {
    dailySuggestedSuggestionsError = l1T("dailyOperations.suggested.serviceError");
    renderDailySuggestedCustomers();
    return;
  }

  dailySuggestedSuggestionsLoading = true;
  dailySuggestedSuggestionsError = "";
  renderDailySuggestedCustomers();
  try {
    const result = await service.load();
    dailySuggestedSuggestionRows = result.rows || [];
    dailySuggestedSuggestionProgress = result.progress || dailySuggestedSuggestionProgress;
  } catch (error) {
    dailySuggestedSuggestionsError = error?.message || l1T("dailyOperations.suggested.customersError");
    console.error("Daily suggestions load failed", error);
  } finally {
    dailySuggestedSuggestionsLoading = false;
    renderDailySuggestedCustomers();
  }
}

function renderDailySuggestedCustomers() {
  const body=document.getElementById("dailySuggestedCustomersBody"),summary=document.getElementById("dailySuggestedCustomersSummary"); if(!body)return; const rows=dailySuggestedCustomers(),progress=dailySuggestedSuggestionProgress||{}; renderDailySuggestedProgress();
  if(dailySuggestedSuggestionsLoading){if(summary)summary.textContent=l1T("dailyOperations.suggested.loadingList");body.innerHTML=dailyEmptyRow(7,l1T("dailyOperations.suggested.loadingCustomers"));return;}
  if(dailySuggestedSuggestionsError){if(summary)summary.textContent=l1T("dailyOperations.suggested.loadListError");body.innerHTML=`<tr><td colspan="7"><div class="daily-suggested-state is-error"><strong>${escapeHtml(l1T("dailyOperations.suggested.loadErrorTitle"))}</strong><small>${escapeHtml(window.PetatoeLocalization?.translateMessage?.(dailySuggestedSuggestionsError)||dailySuggestedSuggestionsError)}</small><button type="button" class="secondary-btn compact-btn" data-daily-suggested-retry>${escapeHtml(l1T("dailyOperations.suggested.retry"))}</button></div></td></tr>`;return;}
  if(summary)summary.textContent=l1T("dailyOperations.suggested.summary",{completed:Number(progress.completed||0),available:rows.length});
  body.innerHTML=rows.length?rows.map((item,index)=>{const whatsappNumber=dailyWhatsAppNumber(item.phone),canAddFollowup=canManageFollowups("add");return `<tr><td>${index+1}</td><td><strong>${escapeHtml(item.customer_name||"—")}</strong><br><small>${escapeHtml(item.customer_number||"")}</small></td><td>${escapeHtml(item.phone||"—")}</td><td>${item.last_contact_date?formatDate(item.last_contact_date):l1T("dailyOperations.suggested.notContacted")}</td><td>${item.latest_quotation_number?`<strong>${escapeHtml(item.latest_quotation_number)}</strong><br><small>${item.latest_quotation_date?formatDate(item.latest_quotation_date):""}</small>`:"—"}</td><td>${escapeHtml(item.representative_name||"—")}</td><td><div class="daily-suggested-actions">${canAddFollowup?`<button type="button" class="secondary-btn compact-btn" data-daily-suggested-followup="${escapeHtml(String(item.customer_id))}">${escapeHtml(l1T("dailyOperations.suggested.addFollowup"))}</button><button type="button" class="primary-btn compact-btn" data-daily-suggested-contacted="${escapeHtml(String(item.customer_id))}" data-daily-suggestion-id="${escapeHtml(String(item.suggestion_id))}">${escapeHtml(l1T("dailyOperations.suggested.contacted"))}</button>`:""}${whatsappNumber?`<a class="daily-whatsapp-btn" href="${escapeHtml(window.WhatsAppTemplateService?.directUrl?.(whatsappNumber,dailyWhatsAppTemplateMessage())||`https://wa.me/${whatsappNumber}`)}" target="_blank" rel="noopener noreferrer">${escapeHtml(l1T("dailyOperations.suggested.whatsapp"))}</a><button type="button" class="daily-whatsapp-share-btn" data-daily-whatsapp-share="${escapeHtml(whatsappNumber)}">${escapeHtml(l1T("dailyOperations.suggested.imageMessage"))}</button>`:""}</div></td></tr>`;}).join(""):`<tr><td colspan="7"><div class="daily-suggested-state"><strong>${escapeHtml(l1T("dailyOperations.suggested.emptyTitle"))}</strong><small>${escapeHtml(l1T("dailyOperations.suggested.emptyNote"))}</small></div></td></tr>`;
}

function canViewDailySuggestionsTeam() {
  return canScreenAction("dailyOperations", "export") || canScreenAction("dailyOperationsSettings", "view");
}

async function loadDailySuggestedTeam(force = false) {
  const panel = document.getElementById("dailySuggestedTeamPanel");
  if (!panel) return;

  const allowed = canViewDailySuggestionsTeam();
  panel.classList.toggle("hidden", !allowed);
  if (!allowed || (dailySuggestedTeamLoading && !force)) return;

  const service = window.DailySuggestionsService;
  if (!service?.loadTeamSummary) {
    dailySuggestedTeamError = l1T("dailyOperations.team.serviceUnavailable");
    renderDailySuggestedTeam();
    return;
  }

  dailySuggestedTeamLoading = true;
  dailySuggestedTeamError = "";
  renderDailySuggestedTeam();
  try {
    dailySuggestedTeamRows = await service.loadTeamSummary();
  } catch (error) {
    dailySuggestedTeamError = error?.message || l1T("dailyOperations.team.loadError");
    console.error("Daily suggestions team summary failed", error);
  } finally {
    dailySuggestedTeamLoading = false;
    renderDailySuggestedTeam();
  }
}

function renderDailySuggestedTeam() {
  const panel=document.getElementById("dailySuggestedTeamPanel"),body=document.getElementById("dailySuggestedTeamBody"),summary=document.getElementById("dailySuggestedTeamSummary"); if(!panel||!body)return; const allowed=canViewDailySuggestionsTeam(); panel.classList.toggle("hidden",!allowed); if(!allowed)return;
  if(dailySuggestedTeamLoading){const message=l1T("dailyOperations.team.loading");if(summary)summary.textContent=message;body.innerHTML=dailyEmptyRow(8,message);return;}
  if(dailySuggestedTeamError){if(summary)summary.textContent=l1T("dailyOperations.team.summaryError");body.innerHTML=`<tr><td colspan="8"><div class="daily-suggested-state is-error"><strong>${escapeHtml(l1T("dailyOperations.team.errorTitle"))}</strong><small>${escapeHtml(window.PetatoeLocalization?.translateMessage?.(dailySuggestedTeamError)||dailySuggestedTeamError)}</small></div></td></tr>`;return;}
  const completed=dailySuggestedTeamRows.reduce((s,r)=>s+Number(r.total_completed||0),0),target=dailySuggestedTeamRows.length*20;if(summary)summary.textContent=l1T("dailyOperations.team.summary",{users:dailySuggestedTeamRows.length,completed,target:target||0});
  body.innerHTML=dailySuggestedTeamRows.length?dailySuggestedTeamRows.map(row=>{const percent=Math.max(0,Math.min(100,Number(row.completion_percent||0)));return `<tr><td><strong>${escapeHtml(row.user_name||row.user_email||"—")}</strong><br><small>${escapeHtml(row.representative_name||row.user_email||"")}</small></td><td>${escapeHtml(row.user_role||"—")}</td><td>${Number(row.total_active||0)}</td><td>${Number(row.total_completed||0)}</td><td>${Number(row.total_completed||0)} / 20</td><td><div class="daily-team-progress"><span style="width:${percent}%"></span></div><small>${percent}%</small></td><td>${Number(row.total_active||0)}</td><td>${row.last_completed_at?formatDate(row.last_completed_at):"—"}</td></tr>`;}).join(""):dailyEmptyRow(8,l1T("dailyOperations.team.empty"));
}

function renderDailyOperations() {
  const today = dailyLocalDate();
  const profile = window.CustomerAuth?.getState?.().profile;

  document.getElementById("dailyOperationsDate").textContent =
    new Date(`${today}T00:00:00`).toLocaleDateString(kyumDisplayDateLocale(), {
      weekday: "long",
      year: "numeric",
      month: "long",
      day: "numeric"
    });

  renderDailySuggestedCustomers();
  loadDailySuggestedCustomers();

  const dailyCrm = dailyOperationsCrmSnapshot || { customers: [], followups: [], quotations: [] };
  const dailyCustomers = dailyCrm.customers || [];
  const dailyFollowups = dailyCrm.followups || [];
  const dailyQuotations = dailyCrm.quotations || [];

  const todayCustomers = dailyCustomers.filter(item =>
    dailyLocalDate(item.createdAt) === today
  );
  const todayFollowups = dailyScopedRows(dailyFollowups).filter(item =>
    dailyLocalDate(item.contactDate || item.createdAt) === today
  );
  const todayQuotations = dailyScopedRows(dailyQuotations).filter(item =>
    dailyLocalDate(item.quotationDate || item.createdAt) === today
  );
  const overdueFollowups = dailyScopedRows(dailyFollowups).filter(item =>
    !item.completed
    && item.nextFollowupDate
    && dailyLocalDate(item.nextFollowupDate) < today
  );

  document.getElementById("dailyNewCustomersCount").textContent =
    todayCustomers.length;
  document.getElementById("dailyCompletedFollowupsCount").textContent =
    todayFollowups.length;
  document.getElementById("dailyQuotationsCount").textContent =
    todayQuotations.length;
  document.getElementById("dailyOverdueFollowupsCount").textContent =
    overdueFollowups.length;

  const followupsBody = document.getElementById("dailyFollowupsBody");
  followupsBody.innerHTML = todayFollowups.length
    ? todayFollowups.map(row => `
      <tr>
        <td><strong>${escapeHtml(row.customerName || "—")}</strong><br><small>${escapeHtml(row.customerPhone || "")}</small></td>
        <td>${escapeHtml(row.representative || "—")}</td>
        <td>${escapeHtml(row.method ? followupMethodLabel(row.method) : "—")}</td>
        <td>${escapeHtml(row.result ? followupResultLabel(row.result) : "—")}</td>
        <td>${row.nextFollowupDate ? formatDate(row.nextFollowupDate) : "—"}</td>
      </tr>`).join("")
    : dailyEmptyRow(5, l1T("dailyOperations.empty.followups"));

  const customersBody = document.getElementById("dailyCustomersBody");
  customersBody.innerHTML = todayCustomers.length
    ? todayCustomers.map(row => `
      <tr>
        <td><strong>${escapeHtml(row.customerNumber || "—")}</strong></td>
        <td>${escapeHtml(row.name || "—")}</td>
        <td>${escapeHtml(customerNeighborhoodLabel(row.neighborhoodId,row.address)||"—")}</td>
        <td>${escapeHtml(row.phone || "—")}</td>
        <td>${dailyDateTime(row.createdAt)}</td>
      </tr>`).join("")
    : dailyEmptyRow(5, l1T("dailyOperations.empty.customers"));

  const quotationsBody = document.getElementById("dailyQuotationsBody");
  quotationsBody.innerHTML = todayQuotations.length
    ? todayQuotations.map(row => `
      <tr>
        <td><strong>${escapeHtml(row.customerName || "—")}</strong></td>
        <td>${escapeHtml(row.representative || "—")}</td>
        <td>${escapeHtml(row.code || row.quotationNumber || "—")}</td>
        <td>${escapeHtml(row.status ? quotationStatusLabel(row.status) : "—")}</td>
        <td>${formatCurrency(row.amount || 0)}</td>
      </tr>`).join("")
    : dailyEmptyRow(5, l1T("dailyOperations.empty.quotations"));

  const overdueBody = document.getElementById("dailyOverdueBody");
  overdueBody.innerHTML = overdueFollowups.length
    ? overdueFollowups.map(row => `
      <tr>
        <td><strong>${escapeHtml(row.customerName || "—")}</strong><br><small>${escapeHtml(row.customerPhone || "")}</small></td>
        <td>${escapeHtml(row.representative || "—")}</td>
        <td>${formatDate(row.nextFollowupDate)}</td>
        <td><span class="daily-overdue-badge">${escapeHtml(l1T("dailyOperations.delay.days",{count:dailyDaysOverdue(row.nextFollowupDate)}))}</span></td>
        <td>${escapeHtml(row.result ? followupResultLabel(row.result) : "—")}</td>
      </tr>`).join("")
    : dailyEmptyRow(5, l1T("dailyOperations.empty.overdue"));
}

async function loadDailyOperations(force = false) {
  if (dailyOperationsLoading || !window.DailyOperationsService) return;
  dailyOperationsLoading = true;
  showDataStatus(
    "dailyOperationsStatus",
    l1T("dailyOperations.status.loading"),
    "info"
  );

  try {
    dailyOperationsCrmSnapshot = await window.DailyOperationsService.listPermissionOwnedCrmData(
      dailyLocalDate(),
      { screenKey: "dailyOperations", force }
    );

    renderDailyOperations();
    await loadDailyWhatsAppTemplate();
    window.DailyLastSaleReport?.load?.();
    await renderCurrentDailySession();
    showDataStatus("dailyOperationsStatus", "");
  } catch (error) {
    console.error("[Daily Operations] Failed to load:", error);
    const rawMessage = error instanceof Error ? error.message : "";
    const isPermissionDenied = /Permission denied:\s*dailyOperations\./i.test(rawMessage);
    showDataStatus(
      "dailyOperationsStatus",
      isPermissionDenied
        ? l1T("dailyOperations.error.permission")
        : l1T("dailyOperations.error.load"),
      "error"
    );
  } finally {
    dailyOperationsLoading = false;
  }
}

async function updateDailyTask(taskKey, completed) {
  const definition = dailyTaskDefinitions.find(item =>
    item.taskKey === taskKey
  );
  const checkbox = document.querySelector(
    `[data-daily-task-checkbox="${CSS.escape(taskKey)}"]`
  );

  if (!dailyTaskCanEdit(definition)) {
    if (checkbox) checkbox.checked = !completed;
    showDataStatus(
      "dailyOperationsStatus",
      l1T("dailyOperations.task.permission"),
      "error"
    );
    return;
  }

  if (checkbox) checkbox.disabled = true;
  showDataStatus(
    "dailyOperationsStatus",
    l1T("dailyOperations.task.saving"),
    "info"
  );

  try {
    const updatedTask = await window.DailyOperationsService.setTaskState(
      taskKey,
      completed
    );
    const currentTaskIndex = dailyTaskRecords.findIndex(row =>
      (updatedTask.id && String(row.id) === String(updatedTask.id)) ||
      (row.taskKey === updatedTask.taskKey && row.userId === updatedTask.userId)
    );
    if (currentTaskIndex >= 0) dailyTaskRecords[currentTaskIndex] = updatedTask;
    else dailyTaskRecords.push(updatedTask);
    renderDailyOperations();
    await Promise.allSettled([
      window.KYUMOfflineReadCache?.invalidate?.(`daily-performance:${updatedTask.workDate || dailyLocalDate()}`),
      window.KYUMOfflineReadCache?.invalidate?.(`daily-activity:${updatedTask.workDate || dailyLocalDate()}`)
    ]);
    const dailyReportView = document.getElementById("dailyPerformanceReport");
    if (dailyReportView && !dailyReportView.classList.contains("hidden")) {
      await loadDailyPerformanceReport(true);
    }
    showDataStatus(
      "dailyOperationsStatus",
      completed
        ? l1T("dailyOperations.task.completed")
        : l1T("dailyOperations.task.reopened"),
      "success"
    );
  } catch (error) {
    if (checkbox) checkbox.checked = !completed;
    showDataStatus(
      "dailyOperationsStatus",
      error instanceof Error
        ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message)
        : l1T("dailyOperations.task.saveError"),
      "error"
    );
  } finally {
    if (checkbox) checkbox.disabled = !dailyTaskCanEdit(definition);
  }
}

function canManageQuotations(action = "edit") {
  return canScreenAction("quotations", action);
}

async function loadQuotationsFromSupabase(force = false) {
  if (quotationsLoading || (quotationsLoaded && !force)) return;
  if (!window.QuotationsService) return;

  quotationsLoading = true;
  showDataStatus("quotationsStatus", navigator.onLine === false ? customerT("contracts.loading.cached","جاري تحميل آخر بيانات عقود العملاء المحفوظة...") : customerT("contracts.loading","جاري تحميل عقود العملاء..."), "info");

  try {
    quotations = await window.QuotationsService.listQuotations({ force });
    quotationsLoaded = true;
    quotationsPage = 1;
    showDataStatus("quotationsStatus", formatOfflineCacheStatus(window.QuotationsService.getLastReadStatus?.()), "info");
    renderQuotations();
    renderCustomers();
    renderDashboard();
  } catch (error) {
    console.error("Quotation loading failed:", error);
    showDataStatus(
      "quotationsStatus",
      error instanceof Error ? window.PetatoeLocalization?.translateMessage?.(error.message) || error.message : customerT("contracts.error.load","تعذر تحميل عقود العملاء."),
      "error"
    );
  } finally {
    quotationsLoading = false;
  }
}

function filteredQuotations() {
  const query = document.getElementById("quotationSearch").value.trim().toLowerCase();
  const status = document.getElementById("quotationStatusFilter").value;
  const rep = document.getElementById("quotationRepFilter").value;
  const workflow = document.getElementById("quotationWorkflowFilter")?.value || "";

  return [...quotations]
    .filter(item => {
      const customer = customerById(item.customerId);
      if (!customer) return false;
      const searchable = [
        item.code,
        item.customerOrderNumber,
        customer.name,
        customer.phone,
        item.representative,
        item.status
      ].join(" ").toLowerCase();

      return (!query || searchable.includes(query))
        && (!status || canonicalQuotationStatus(item.status) === status)
        && (!workflow || (workflow === "converted" ? Boolean(item.installationRequestId) : !item.installationRequestId && !item.salesInvoiceId))
        && (!rep || item.representative === rep);
    })
    .sort((a, b) => String(b.quotationDate).localeCompare(String(a.quotationDate)));
}

function renderQuotations() {
  const workflow = document.getElementById("quotationWorkflowFilter")?.value || "";
  const workflowRows = quotations.filter(item => !workflow || (workflow === "converted" ? Boolean(item.installationRequestId) : !item.installationRequestId && !item.salesInvoiceId));
  const totalValue = workflowRows.reduce((sum, item) => sum + Number(item.amount || 0), 0);
  const accepted = workflowRows.filter(item => item.status === "مقبول");
  const acceptedValue = accepted.reduce((sum, item) => sum + Number(item.amount || 0), 0);
  const rejected = workflowRows.filter(item => item.status === "مرفوض").length;
  const conversionRate = workflowRows.length
    ? (accepted.length / workflowRows.length) * 100
    : 0;

  document.getElementById("quotationStats").innerHTML = [
    [customerT("contracts.stats.total","إجمالي العقود"), workflowRows.length],
    [customerT("contracts.stats.totalValue","إجمالي القيمة"), formatCurrency(totalValue)],
    [customerT("contracts.stats.accepted","العقود المقبولة"), accepted.length],
    [customerT("contracts.stats.acceptedValue","قيمة العقود المقبولة"), formatCurrency(acceptedValue)],
    [customerT("contracts.stats.rejected","العقود المرفوضة"), rejected],
    [customerT("contracts.stats.conversion","نسبة التحويل"), `${conversionRate.toFixed(1)}%`]
  ].map(([label, value]) =>
    `<article class="followup-stat"><span>${label}</span><strong>${value}</strong></article>`
  ).join("");

  const allRows = filteredQuotations();
  const body = document.getElementById("quotationsTableBody");
  const pageCount = Math.max(1, Math.ceil(allRows.length / QUOTATIONS_PAGE_SIZE));

  if (quotationsPage > pageCount) quotationsPage = pageCount;
  const start = (quotationsPage - 1) * QUOTATIONS_PAGE_SIZE;
  const rows = allRows.slice(start, start + QUOTATIONS_PAGE_SIZE);

  if (!rows.length) {
    body.innerHTML = `<tr><td colspan="10" class="empty-state">${
      quotationsLoaded ? customerT("contracts.empty","لا توجد عقود مطابقة.") : customerT("contracts.loading","جاري تحميل عقود العملاء...")
    }</td></tr>`;
  } else {
    body.innerHTML = rows.map(item => {
      const customer = customerById(item.customerId);
      const customerName = customer?.name || item.customerName || customerT("customers.unknown","عميل غير معروف");
      const customerPhone = customer?.phone || item.customerPhone || "—";
      const canonicalStatus = canonicalQuotationStatus(item.status);
      const statusClass = quotationStatusClass(canonicalStatus);

      return `
        <tr>
          <td><strong>${escapeHtml(item.code)}</strong></td>
          <td>${escapeHtml(customerName)}</td>
          <td>${escapeHtml(customerPhone)}</td>
          <td>${escapeHtml(item.representative || "—")}</td>
          <td>${formatDate(item.quotationDate)}</td>
          <td class="quotation-value">${formatCurrency(item.amount)}</td>
          <td><span class="quotation-status quotation-status-${statusClass}">${escapeHtml(quotationStatusLabel(canonicalStatus))}</span></td>
          <td>${formatDate(item.expiryDate)}</td>
          <td>${escapeHtml(item.rejectionReason || "—")}</td>
          <td>
            <div class="row-actions">
              ${canonicalStatus === "مقبول" && !item.installationRequestId && !item.salesInvoiceId && canScreenAction("installationRequestNew", "add") ? `<button class="primary-btn compact-btn" data-create-installation-from-quotation="${item.id}">${customerT("contracts.action.createAppointment","")}</button>` : ""}
              ${canonicalStatus === "مقبول" && !item.installationRequestId && !item.salesInvoiceId && canScreenAction("salesInvoices", "add") ? `<button class="secondary-btn compact-btn" data-create-invoice-from-quotation="${item.id}">${customerT("contracts.action.toInvoice","")}</button>` : ""}
              ${item.salesInvoiceId && canScreenAction("salesInvoices", "view") ? `<button class="secondary-btn compact-btn" data-open-sales-invoice="${item.salesInvoiceId}">${customerT("contracts.action.openInvoice","")}</button>` : ""}
              ${item.installationRequestId && canScreenAction("installationRequests", "view") ? `<button class="secondary-btn compact-btn" data-open-installation-request="${item.installationRequestId}">${customerT("contracts.action.openAppointment","")}</button>` : ""}
              ${canManageQuotations("edit") ? `<button class="edit-btn" data-edit-quotation="${item.id}">${escapeHtml(l1T("customers.action.edit"))}</button>` : ""}
              ${canManageQuotations("delete") ? `<button class="delete-btn" data-delete-quotation="${item.id}">${escapeHtml(l1T("customers.action.delete"))}</button>` : ""}
            </div>
          </td>
        </tr>`;
    }).join("");
  }

  const info = document.getElementById("quotationsPaginationInfo");
  const pageNumber = document.getElementById("quotationsPageNumber");
  const prev = document.getElementById("quotationsPrevPage");
  const next = document.getElementById("quotationsNextPage");

  if (info) info.textContent = customerT("contracts.count",`${allRows.length} عقد`,{count:allRows.length});
  if (pageNumber) pageNumber.textContent = `${quotationsPage} / ${pageCount}`;
  if (prev) prev.disabled = quotationsPage <= 1;
  if (next) next.disabled = quotationsPage >= pageCount;
}

async function openQuotationDialog(quotation = null, customerId = null) {
  const action = quotation ? "edit" : "add";
  if (!requireScreenAction("quotations", action, l1T(quotation ? "contracts.permission.edit" : "contracts.permission.add"))) return;
  if (!(await ensureOperationalReferenceData())) return;
  editingQuotationId = quotation?.id || null;
  document.getElementById("quotationDialogTitle").textContent =
    quotation ? customerT("contracts.dialog.edit","تعديل العقد") : customerT("contracts.dialog.add","إضافة عقد");

  document.getElementById("quotationId").value = quotation?.id || "";
  document.getElementById("quotationCode").value = quotation?.code || nextQuotationCode();
  document.getElementById("quotationCustomerOrderNumber").value = quotation?.customerOrderNumber || "";
  document.getElementById("quotationCustomer").value =
    quotation?.customerId || customerId || customers[0]?.id || "";
  syncQuotationCustomerSearchFromSelect();
  document.getElementById("quotationRepresentative").value = operationalDefaultRepresentativeId(
    quotation?.representativeId || customerById(customerId)?.representativeId
  );
  document.getElementById("quotationDate").value = quotation?.quotationDate || todayIso();
  document.getElementById("quotationAmount").value = quotation?.amount ?? "";
  document.getElementById("quotationStatus").value = canonicalQuotationStatus(quotation?.status);
  document.getElementById("quotationExpiryDate").value = quotation?.expiryDate || "";
  document.getElementById("quotationRejectionReason").value =
    quotation?.rejectionReasonId || "";
  document.getElementById("quotationDescription").value = quotation?.description || "";
  document.getElementById("quotationNotes").value = quotation?.notes || "";

  document.getElementById("quotationDialog").showModal();
}

function closeQuotationDialog() {
  document.getElementById("quotationDialog").close();
  document.getElementById("quotationForm").reset();
  setQuotationCustomerSelection("", { close: true });
  editingQuotationId = null;
}

async function handleQuotationSubmit(event) {
  const action = editingQuotationId ? "edit" : "add";
  if (!requireScreenAction("quotations", action, l1T("contracts.permission.save"))) return;
  event.preventDefault();

  if (!canManageQuotations(action)) {
    alert(l1T("contracts.permission.manage"));
    return;
  }

  const code = document.getElementById("quotationCode").value.trim();
  const customerId = document.getElementById("quotationCustomer").value;
  const representativeId = document.getElementById("quotationRepresentative").value;
  const status = canonicalQuotationStatus(document.getElementById("quotationStatus").value);
  const rejectionReasonId = document.getElementById("quotationRejectionReason").value || null;
  const amount = Number(document.getElementById("quotationAmount").value || 0);

  if (!code) {
    alert(l1T("contracts.validation.number"));
    document.getElementById("quotationCode").focus();
    return;
  }

  if (!customerId) {
    alert(customerT("followups.error.chooseCustomer","اختر العميل."));
    return;
  }

  if (!representativeId) {
    alert(customerT("followups.error.chooseRep","اختر المندوب المسؤول."));
    return;
  }

  if (amount < 0) {
    alert(l1T("contracts.validation.amount"));
    return;
  }

  if (status === "مرفوض" && !rejectionReasonId) {
    alert(l1T("contracts.validation.rejectionReason"));
    document.getElementById("quotationRejectionReason").focus();
    return;
  }

  const submitButton = event.submitter;

  try {
    const duplicate = navigator.onLine === false
      ? quotations.find(item => String(item.id) !== String(editingQuotationId || "") && String(item.code || "").trim().toLowerCase() === code.toLowerCase())
      : await window.QuotationsService.findByNumber(code, editingQuotationId);

    if (duplicate) {
      alert(l1T("contracts.validation.duplicate", { code }));
      document.getElementById("quotationCode").focus();
      return;
    }

    if (submitButton) {
      submitButton.disabled = true;
      submitButton.textContent = l1T("contracts.dialog.saving");
    }

    await window.QuotationsService.saveQuotation({
      id: editingQuotationId,
      updatedAt: editingQuotationId ? (quotations.find(item => String(item.id) === String(editingQuotationId))?.updatedAt || "") : "",
      code,
      customerOrderNumber: document.getElementById("quotationCustomerOrderNumber").value.trim(),
      customerId,
      representativeId,
      quotationDate: document.getElementById("quotationDate").value,
      amount,
      status,
      expiryDate: document.getElementById("quotationExpiryDate").value,
      rejectionReasonId,
      description: document.getElementById("quotationDescription").value,
      notes: document.getElementById("quotationNotes").value
    });

    closeQuotationDialog();
    quotationsLoaded = false;
    customersLoaded = false;

    await Promise.all([
      loadQuotationsFromSupabase(true),
      loadCustomersFromSupabase(true)
    ]);
  } catch (error) {
    alert(error instanceof Error ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message) : l1T("contracts.error.save"));
  } finally {
    if (submitButton) {
      submitButton.disabled = false;
      submitButton.textContent = l1T("contracts.dialog.save");
    }
  }
}

async function deleteQuotation(id) {
  if (!requireScreenAction("quotations", "delete", l1T("contracts.permission.delete"))) return;
  if (!canManageQuotations("delete")) {
    alert(l1T("contracts.permission.delete"));
    return;
  }

  const item = quotations.find(quotation => quotation.id === id);
  if (!item) return;

  if (!confirm(l1T("contracts.confirm.delete", { code: item.code }))) return;

  try {
    const result = await window.QuotationsService.deleteQuotation(item);
    if (result?.queued) {
      quotations = quotations.filter(row => String(row.id) !== String(item.id));
      quotationsLoaded = true;
      renderQuotations();
      renderCustomers();
      renderDashboard();
      return;
    }
    quotationsLoaded = false;
    customersLoaded = false;

    await Promise.all([
      loadQuotationsFromSupabase(true),
      loadCustomersFromSupabase(true)
    ]);
  } catch (error) {
    alert(error instanceof Error ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message) : l1T("contracts.error.delete"));
  }
}


function formatDate(value) {
  if (!value) return "—";
  const date = new Date(`${value}T00:00:00`);
  return Number.isNaN(date.getTime()) ? value : new Intl.DateTimeFormat(kyumDisplayDateLocale()).format(date);
}

function escapeHtml(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#039;");
}


function collapseAllSidebarGroups() {
  document.querySelectorAll(".nav-group").forEach(group => {
    group.classList.add("is-collapsed");
    group.querySelector(".nav-group-toggle")?.setAttribute("aria-expanded", "false");
  });
}

function initializeSidebarGroups() {
  collapseAllSidebarGroups();

  const groups = Array.from(document.querySelectorAll(".nav-group"));
  const defaultGroup = groups.find(group => group.dataset.defaultOpen === "true");
  if (defaultGroup) {
    defaultGroup.classList.remove("is-collapsed");
    defaultGroup.querySelector(".nav-group-toggle")?.setAttribute("aria-expanded", "true");
  }

  groups.forEach(group => {
    const toggle = group.querySelector(".nav-group-toggle");
    toggle?.addEventListener("click", event => {
      event.stopPropagation();
      const willOpen = group.classList.contains("is-collapsed");

      groups.forEach(otherGroup => {
        if (otherGroup === group) return;
        otherGroup.classList.add("is-collapsed");
        otherGroup.querySelector(".nav-group-toggle")?.setAttribute("aria-expanded", "false");
      });

      group.classList.toggle("is-collapsed", !willOpen);
      toggle.setAttribute("aria-expanded", String(willOpen));
    });
  });
}

function setSidebarOpen(isOpen) {
  const sidebar = document.getElementById("mainSidebar");
  const launcher = document.getElementById("sidebarMenuToggle");
  const backdrop = document.getElementById("sidebarBackdrop");
  const sidebarHost = document.getElementById("sidebarLauncherHost");
  const header = document.getElementById("appHeader");
  const title = header?.querySelector(".topbar-title");
  if (!sidebar || !launcher || !backdrop || !sidebarHost || !header) return;

  // Keep the menu launcher inside the fixed header on mobile and desktop.
  // The opened drawer uses a dedicated static KYUM brand area instead.
  if (launcher.parentElement !== header) {
    if (title) header.insertBefore(launcher, title);
    else header.prepend(launcher);
  }

  if (!isOpen && sidebar.contains(document.activeElement)) {
    launcher.focus({ preventScroll: true });
  }
  if ("inert" in sidebar) sidebar.inert = !isOpen;
  sidebar.classList.toggle("is-open", isOpen);
  sidebar.setAttribute("aria-hidden", String(!isOpen));
  launcher.setAttribute("aria-expanded", String(isOpen));
  backdrop.classList.toggle("hidden", !isOpen);
  backdrop.setAttribute("aria-hidden", String(!isOpen));
  document.body.classList.toggle("sidebar-menu-open", isOpen);

  collapseAllSidebarGroups();

  if (isOpen) {
    requestAnimationFrame(() => launcher.focus());
  }
}

function petatoeSharedT(key, fallback = '') {
  const value = window.PetatoeLocalization?.t?.(key);
  return value && value !== key ? value : fallback;
}

function initializeDynamicSidebar() {
  const launcher = document.getElementById("sidebarMenuToggle");
  const backdrop = document.getElementById("sidebarBackdrop");
  const sidebar = document.getElementById("mainSidebar");
  if (!launcher || !sidebar || launcher.dataset.initialized === "true") return;

  launcher.dataset.initialized = "true";

  launcher.addEventListener("click", event => {
    event.stopPropagation();
    setSidebarOpen(launcher.getAttribute("aria-expanded") !== "true");
  });

  backdrop?.addEventListener("click", () => setSidebarOpen(false));
  document.getElementById("sidebarCloseBtn")?.addEventListener("click", event => {
    event.preventDefault();
    event.stopPropagation();
    setSidebarOpen(false);
  });

  const headerUserName = document.getElementById("currentUserName");
  const headerUserRole = document.getElementById("currentUserRoleLabel");
  const sidebarUserName = document.getElementById("sidebarCurrentUserName");
  if (headerUserName && sidebarUserName) {
    const syncHeaderIdentity = () => {
      sidebarUserName.textContent = headerUserName.textContent || petatoeSharedT("sidebar.userFallback");
      if (headerUserRole) headerUserRole.textContent = roleLabel(currentRole()) || petatoeSharedT("shared.header.systemUser");
    };
    syncHeaderIdentity();
    new MutationObserver(syncHeaderIdentity).observe(headerUserName, { childList: true, characterData: true, subtree: true });
  }

  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && launcher.getAttribute("aria-expanded") === "true") {
      setSidebarOpen(false);
      launcher.focus();
    }
  });
}

initializeSidebarGroups();
initializeDynamicSidebar();

function updateGlassHeaderState() {
  const header = document.getElementById("appHeader");
  if (!header) return;
  header.classList.toggle("is-scrolled", window.scrollY > 18);
}

function initializeGlassHeader() {
  updateGlassHeaderState();
  window.addEventListener("scroll", updateGlassHeaderState, { passive: true });
}

initializeGlassHeader();

function initializeKyumScrollControl() {
  const button = document.getElementById("kyumScrollControl");
  if (!button || button.dataset.initialized === "true") return;

  button.dataset.initialized = "true";
  let clickTimer = null;
  let clickCount = 0;

  const scrollToTop = () => {
    window.scrollTo({
      top: 0,
      behavior: "smooth"
    });
  };

  const scrollToBottom = () => {
    const bottom = Math.max(
      document.documentElement.scrollHeight,
      document.body.scrollHeight
    );

    window.scrollTo({
      top: bottom,
      behavior: "smooth"
    });
  };

  button.addEventListener("click", () => {
    clickCount += 1;

    if (clickCount === 1) {
      clickTimer = window.setTimeout(() => {
        scrollToTop();
        clickCount = 0;
        clickTimer = null;
      }, 260);
      return;
    }

    if (clickCount === 2) {
      if (clickTimer) window.clearTimeout(clickTimer);
      scrollToBottom();
      clickCount = 0;
      clickTimer = null;
    }
  });

  button.addEventListener("keydown", event => {
    if (event.key === "Home") {
      event.preventDefault();
      scrollToTop();
    }

    if (event.key === "End") {
      event.preventDefault();
      scrollToBottom();
    }
  });

  button.classList.add("is-visible");
}

initializeKyumScrollControl();

function getKyumTheme() {
  return document.documentElement.dataset.theme === "dark" ? "dark" : "light";
}

function applyKyumTheme(theme, persist = true) {
  const safeTheme = theme === "dark" ? "dark" : "light";
  const root = document.documentElement;
  const button = document.getElementById("themeToggleButton");
  const themeColor = document.getElementById("browserThemeColor");

  root.dataset.theme = safeTheme;
  root.style.colorScheme = safeTheme;
  document.body?.classList.toggle("dark-mode", safeTheme === "dark");
  document.body?.setAttribute("data-theme", safeTheme);

  if (themeColor) {
    themeColor.setAttribute("content", safeTheme === "dark" ? "#0b1220" : "#f4f7fb");
  }

  if (button) {
    const darkActive = safeTheme === "dark";
    button.setAttribute("aria-pressed", String(darkActive));
    button.setAttribute(
      "aria-label",
      darkActive
        ? petatoeSharedT("shared.header.themeEnableLight")
        : petatoeSharedT("shared.header.themeEnableDark")
    );
    button.title = darkActive
      ? petatoeSharedT("shared.header.themeSwitchLight")
      : petatoeSharedT("shared.header.themeSwitchDark");
  }

  if (persist) {
    localStorage.setItem("kyum-color-theme", safeTheme);
  }
}

function formatAboutDate(value) {
  if (!value) return "—";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return String(value);
  return new Intl.DateTimeFormat(l1Locale(), { dateStyle: "medium", timeStyle: "short" }).format(date);
}

function setAboutActionStatus(message, isError = false) {
  const status = document.getElementById("aboutActionStatus");
  if (!status) return;
  status.textContent = message || "";
  status.classList.toggle("hidden", !message);
  status.classList.toggle("error", Boolean(isError));
}

function renderAboutAppCenter() {
  const api = window.KYUM_UPDATE;
  if (!api) return;
  const state = api.getStatus?.() || {};
  const manifest = state.manifest || {};
  const release = state.latestRelease || null;
  const currentVersion = api.currentVersion || window.KYUM_RELEASE_VERSION || "—";
  const currentBuild = manifest.build || window.KYUM_RELEASE_BUILD || "—";

  const setText = (id, value) => {
    const node = document.getElementById(id);
    if (node) node.textContent = value;
  };
  setText("aboutCurrentVersion", `v${currentVersion}`);
  setText("aboutCurrentBuild", currentBuild);
  setText("aboutReleaseDate", manifest.releaseDate || "—");
  setText("aboutLastUpdateCheck", state.lastCheckedAt ? formatAboutDate(state.lastCheckedAt) : l1T("aboutApp.lastCheck.none"));

  const badge = document.getElementById("aboutUpdateStatusBadge");
  const headline = document.getElementById("aboutUpdateHeadline");
  const message = document.getElementById("aboutUpdateMessage");
  const latestBlock = document.getElementById("aboutLatestVersionBlock");
  const latestVersion = document.getElementById("aboutLatestVersion");
  const notes = document.getElementById("aboutReleaseNotes");
  const updateButton = document.getElementById("aboutUpdateNowBtn");
  if (!badge || !headline || !message || !latestBlock || !latestVersion || !notes || !updateButton) return;

  badge.className = "about-status-badge";
  if (state.checking) {
    badge.textContent = l1T("aboutApp.state.checkingBadge");
    badge.classList.add("is-pending");
    headline.textContent = l1T("aboutApp.state.checkingHeadline");
    message.textContent = l1T("aboutApp.state.checkingMessage");
  } else if (state.lastError) {
    badge.textContent = l1T("aboutApp.state.errorBadge");
    badge.classList.add("is-error");
    headline.textContent = l1T("aboutApp.state.errorHeadline");
    message.textContent = l1T("aboutApp.state.errorMessage");
  } else if (release) {
    badge.textContent = release.forceUpdate ? l1T("aboutApp.state.required") : l1T("aboutApp.state.available");
    badge.classList.add("is-warning");
    headline.textContent = l1T("aboutApp.state.newVersion", { version: release.version });
    message.textContent = l1T("aboutApp.state.updateMessage");
  } else {
    badge.textContent = l1T("aboutApp.state.currentBadge");
    badge.classList.add("is-success");
    headline.textContent = l1T("aboutApp.state.currentHeadline");
    message.textContent = l1T("aboutApp.state.currentMessage");
  }

  latestBlock.classList.toggle("hidden", !release);
  updateButton.classList.toggle("hidden", !release);
  if (release) {
    latestVersion.textContent = `v${release.version}`;
    notes.replaceChildren(...(Array.isArray(release.notes) ? release.notes : []).map(note => {
      const item = document.createElement("li");
      item.textContent = note;
      return item;
    }));
  } else {
    notes.replaceChildren();
  }
}

function initializeAboutAppCenter() {
  const view = document.getElementById("aboutAppView");
  if (!view || view.dataset.initialized === "true") return;
  view.dataset.initialized = "true";

  document.getElementById("aboutCheckUpdatesBtn")?.addEventListener("click", async event => {
    event.currentTarget.disabled = true;
    setAboutActionStatus(l1T("aboutApp.check.running"));
    try {
      const result = await window.KYUM_UPDATE?.checkDetailed?.();
      setAboutActionStatus(result?.latestRelease ? l1T("aboutApp.check.available", { version: result.latestRelease.version }) : l1T("aboutApp.check.current"));
    } catch (error) {
      console.error("Manual update check failed", error);
      setAboutActionStatus(l1T("aboutApp.check.failed"), true);
    } finally {
      event.currentTarget.disabled = false;
      renderAboutAppCenter();
    }
  });

  document.getElementById("aboutUpdateNowBtn")?.addEventListener("click", () => {
    const release = window.KYUM_UPDATE?.getStatus?.().latestRelease;
    if (release) window.KYUM_UPDATE?.updateNow?.(release);
  });

  document.getElementById("aboutClearCacheBtn")?.addEventListener("click", async event => {
    event.currentTarget.disabled = true;
    setAboutActionStatus(l1T("aboutApp.cache.clearing"));
    try {
      await window.KYUM_UPDATE?.clearCaches?.();
      window.setTimeout(() => window.KYUM_UPDATE?.reload?.(), 250);
    } catch (error) {
      console.error("Cache clear failed", error);
      setAboutActionStatus(l1T("aboutApp.cache.failed"), true);
      event.currentTarget.disabled = false;
    }
  });

  document.getElementById("aboutCopyVersionBtn")?.addEventListener("click", async () => {
    const state = window.KYUM_UPDATE?.getStatus?.() || {};
    const manifest = state.manifest || {};
    const text = [
      l1T("aboutApp.copy.product"),
      l1T("aboutApp.copy.version", { value: window.KYUM_UPDATE?.currentVersion || "—" }),
      l1T("aboutApp.copy.build", { value: manifest.build || "—" }),
      l1T("aboutApp.copy.environment"),
      l1T("aboutApp.copy.url", { value: location.href })
    ].join("\n");
    try {
      await navigator.clipboard.writeText(text);
      setAboutActionStatus(l1T("aboutApp.copy.success"));
    } catch {
      setAboutActionStatus(l1T("aboutApp.copy.failed"), true);
    }
  });

  window.addEventListener("kyum-update-state", renderAboutAppCenter);
}

function initializeKyumThemeToggle() {
  const button = document.getElementById("themeToggleButton");
  if (!button || button.dataset.initialized === "true") return;

  button.dataset.initialized = "true";
  applyKyumTheme(getKyumTheme(), false);

  button.addEventListener("click", () => {
    applyKyumTheme(getKyumTheme() === "dark" ? "light" : "dark");
  });
}

initializeKyumThemeToggle();

window.addEventListener("petatoe-language-changed", () => {
  applyKyumTheme(getKyumTheme(), false);
  const roleNode = document.getElementById("currentUserRoleLabel");
  if (roleNode && !roleLabel(currentRole())) roleNode.textContent = petatoeSharedT("shared.header.systemUser");
});

// Phase M7.2.1 — stable public navigation bridge for mobile controls.
window.KYUMNavigateTo = (viewKey, options = {}) => {
  const normalizedView = String(viewKey || "").trim();
  const button = document.querySelector(`.nav-item[data-view="${CSS.escape(normalizedView)}"]`);
  if (button && options.fromSidebar === true) return openSidebarView(button);
  return switchView(normalizedView, {
    ...options,
    trustedNavigation: normalizedView === "dailyOperations"
  });
};

function initializeHeaderBackButton() {
  const button = document.getElementById("headerBackButton");
  if (!button || button.dataset.initialized === "true") return;
  button.dataset.initialized = "true";
  button.addEventListener("click", () => {
    if (button.disabled || currentAppHistoryDepth() <= 0) return;
    window.history.back();
  });
  updateHeaderBackButton();
}

initializeHeaderBackButton();

function setHeaderUserMenuOpen(isOpen) {
  const menu = document.getElementById("headerUserMenu");
  const button = document.getElementById("headerUserMenuButton");
  const dropdown = document.getElementById("headerUserMenuDropdown");
  if (!menu || !button || !dropdown) return;

  menu.classList.toggle("is-open", isOpen);
  dropdown.classList.toggle("hidden", !isOpen);
  button.setAttribute("aria-expanded", String(isOpen));
}

function initializeHeaderUserMenu() {
  const menu = document.getElementById("headerUserMenu");
  const button = document.getElementById("headerUserMenuButton");
  if (!menu || !button || menu.dataset.initialized === "true") return;

  menu.dataset.initialized = "true";

  button.addEventListener("click", event => {
    event.stopPropagation();
    setHeaderUserMenuOpen(button.getAttribute("aria-expanded") !== "true");
  });

  document.addEventListener("click", event => {
    if (!menu.contains(event.target)) {
      setHeaderUserMenuOpen(false);
    }
  });

  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && button.getAttribute("aria-expanded") === "true") {
      setHeaderUserMenuOpen(false);
      button.focus();
    }
  });
}

initializeHeaderUserMenu();

window.addEventListener("customer-auth-ready", () => {
  const requested = routeFromLocation();
  const fallback = window.CustomerPermissions?.firstAllowedScreen?.("dashboard");
  const target = requested && views[requested] ? requested : fallback;
  if (target) switchView(target, { silent: true, replaceHistory: !requested });
});

window.addEventListener("popstate", () => {
  const requested = routeFromLocation();
  if (!requested || !views[requested]) return;
  switchView(requested, { silent: true, fromHistory: true, replaceHistory: true });
});

window.addEventListener("hashchange", () => {
  const requested = routeFromLocation();
  if (!requested || requested === activeViewKey || !views[requested]) return;
  switchView(requested, { silent: true, fromHistory: true, replaceHistory: true });
});

function openSidebarView(button) {
  if (!button || button.disabled || button.classList.contains("hidden")) return false;

  const viewKey = String(button.dataset.view || "").trim();
  if (!viewKey || !views[viewKey]) return false;

  // Phase M7.3.1: perform the view transition synchronously before closing the
  // mobile sidebar. Closing the drawer first previously changed focus/layout
  // state and could cancel the deferred dailyOperations transition.
  const opened = switchView(viewKey, {
    trustedNavigation: viewKey === "dailyOperations"
  });

  if (!opened) return false;

  setSidebarOpen(false);
  document.getElementById("mobileBottomMenu")?.classList.remove("is-active");

  // Keep the active navigation state deterministic after the drawer animation.
  requestAnimationFrame(() => {
    document.querySelectorAll(".nav-item[data-view]").forEach(item => {
      item.classList.toggle("active", item.dataset.view === viewKey);
    });
  });

  return true;
}

// Phase M7.3.2 — dedicated Daily Operations navigation binding.
// The first root item is handled directly because the mobile drawer can consume
// its synthesized click after a touch. Pointer-up performs the transition before
// any drawer state mutation; the following click is suppressed as a duplicate.
function initializeDailyOperationsNavigation() {
  const button = document.getElementById("dailyOperationsNavButton")
    || document.querySelector('.nav-item[data-view="dailyOperations"]');
  if (!button || button.dataset.dailyNavigationBound === "true") return;

  button.dataset.dailyNavigationBound = "true";
  let lastPointerNavigationAt = 0;

  const navigate = event => {
    if (event.type === "click" && performance.now() - lastPointerNavigationAt < 700) {
      event.preventDefault();
      event.stopImmediatePropagation();
      return;
    }

    event.preventDefault();
    event.stopImmediatePropagation();

    const opened = switchView("dailyOperations", { trustedNavigation: true });
    if (!opened) return;

    setSidebarOpen(false);
    document.getElementById("mobileBottomMenu")?.classList.remove("is-active");
  };

  button.addEventListener("pointerup", event => {
    if (event.pointerType === "mouse" && event.button !== 0) return;
    lastPointerNavigationAt = performance.now();
    navigate(event);
  }, { capture: true });

  button.addEventListener("click", navigate, { capture: true });
}

initializeDailyOperationsNavigation();

// One bubbling handler owns all remaining sidebar destinations.
document.addEventListener("click", event => {
  const button = event.target.closest?.(".nav-item[data-view]");
  if (!button || button.dataset.view === "dailyOperations") return;

  event.preventDefault();
  event.stopPropagation();
  openSidebarView(button);
});

document.querySelector("[data-open-customers]").addEventListener("click", () => switchView("customers"));

["dashboardRepFilter", "dashboardDateFrom", "dashboardDateTo"].forEach(id => {
  document.getElementById(id).addEventListener("change", () => {
    syncDashboardDatePlaceholderState();
    if (document.body.classList.contains("mobile-dashboard-sheet-open")) return;
    renderDashboard();
  });
});

document.addEventListener("kyum-apply-dashboard-filters", () => renderDashboard());
initializeDashboardCalendar();
syncDashboardDatePlaceholderState();

document.getElementById("resetDashboardFilters").addEventListener("click", () => {
  document.getElementById("dashboardRepFilter").value = "";
  
  
  document.getElementById("dashboardDateFrom").value = "";
  document.getElementById("dashboardDateTo").value = "";
  syncDashboardDatePlaceholderState();
  if (!document.body.classList.contains("mobile-dashboard-sheet-open")) renderDashboard();
});

document.querySelector("[data-open-followups]").addEventListener("click", () => switchView("followups"));

document.getElementById("addCustomerBtn").addEventListener("click", () => openCustomerDialog());
document.getElementById("customerType")?.addEventListener("change", syncCustomerContactPersonField);
document.getElementById("addFollowupBtn").addEventListener("click", () => openFollowupDialog());
document.getElementById("addQuotationBtn").addEventListener("click", () => openQuotationDialog());
document.getElementById("closeQuotationDialogBtn").addEventListener("click", closeQuotationDialog);
document.getElementById("cancelQuotationDialogBtn").addEventListener("click", closeQuotationDialog);
document.getElementById("quotationForm").addEventListener("submit", handleQuotationSubmit);
document.getElementById("closeFollowupDialogBtn").addEventListener("click", closeFollowupDialog);
document.getElementById("cancelFollowupDialogBtn").addEventListener("click", closeFollowupDialog);
document.getElementById("followupForm").addEventListener("submit", handleFollowupSubmit);
document.getElementById("closeCustomerDetailsBtn").addEventListener("click", () => document.getElementById("customerDetailsDialog").close());
document.getElementById("customer360EditBtn")?.addEventListener("click", () => {
  const dialog = document.getElementById("customerDetailsDialog");
  const customer = customerById(dialog.dataset.customerId);
  if (!customer) return;
  dialog.close();
  openCustomerDialog(customer);
});
document.getElementById("customer360AddFollowupBtn")?.addEventListener("click", () => {
  const dialog = document.getElementById("customerDetailsDialog");
  const customerId = dialog.dataset.customerId;
  if (!customerId) return;
  dialog.close();
  openFollowupDialog(customerId);
});

document.getElementById("customer360ExportBtn")?.addEventListener("click", () => {
  if (!currentCustomer360View) return;
  document.getElementById("customer360ExportSubtitle").textContent =
    `${currentCustomer360View.customer.name} · ${currentCustomer360View.customer.phone || l1T('customer360.export.noMobile')}`;
  document.getElementById("customer360ExportDialog").showModal();
});

function closeCustomer360ExportDialog() {
  document.getElementById("customer360ExportDialog").close();
}

document.getElementById("closeCustomer360ExportDialogBtn")?.addEventListener(
  "click",
  closeCustomer360ExportDialog
);
document.getElementById("closeCustomer360ExportDialogFooterBtn")?.addEventListener(
  "click",
  closeCustomer360ExportDialog
);

document.getElementById("customer360ExportExcelBtn")?.addEventListener("click", () => {
  if (!currentCustomer360View) return;
  try {
    window.Customer360Export.createExcel(currentCustomer360View);
  } catch (error) {
    alert(error instanceof Error ? window.PetatoeLocalization?.translateMessage?.(error.message) || error.message : l1T("customer360.export.excelError"));
  }
});

document.getElementById("customer360ExportPdfBtn")?.addEventListener("click", () => {
  if (!currentCustomer360View) return;
  try {
    window.Customer360Export.openPrint(currentCustomer360View);
  } catch (error) {
    alert(error instanceof Error ? window.PetatoeLocalization?.translateMessage?.(error.message) || error.message : l1T("customer360.export.pdfError"));
  }
});

document.getElementById("customer360PrintBtn")?.addEventListener("click", () => {
  if (!currentCustomer360View) return;
  try {
    window.Customer360Export.openPrint(currentCustomer360View);
  } catch (error) {
    alert(error instanceof Error ? window.PetatoeLocalization?.translateMessage?.(error.message) || error.message : l1T("customer360.export.printError"));
  }
});

document.getElementById("customer360ExportPngBtn")?.addEventListener("click", async () => {
  if (!currentCustomer360View) return;

  const button = document.getElementById("customer360ExportPngBtn");
  button.disabled = true;
  button.textContent = l1T('reportsOverview.export.creatingPng');

  try {
    await window.Customer360Export.createPng(
      document.querySelector("#customerDetailsDialog .customer360-shell"),
      currentCustomer360View
    );
  } catch (error) {
    alert(error instanceof Error ? window.PetatoeLocalization?.translateMessage?.(error.message) || error.message : l1T("customer360.export.pngError"));
  } finally {
    button.disabled = false;
    button.textContent = l1T('reportsOverview.export.exportPng');
  }
});


document.getElementById("closeDialogBtn").addEventListener("click", closeCustomerDialog);
document.getElementById("cancelDialogBtn").addEventListener("click", closeCustomerDialog);
document.getElementById("customerForm").addEventListener("submit", handleCustomerSubmit);

["customerSearch"].forEach(id => {
  const control = document.getElementById(id);
  if (!control) return;
  control.addEventListener("input", () => {
    customersPage = 1;
    renderCustomers();
  });
  control.addEventListener("change", () => {
    customersPage = 1;
    renderCustomers();
  });
});

["followupSearch", "followupStatusFilter", "followupRepFilter"].forEach(id => {
  document.getElementById(id).addEventListener("input", () => {
    followupsPage = 1;
    renderFollowups();
  });
  document.getElementById(id).addEventListener("change", () => {
    followupsPage = 1;
    renderFollowups();
  });
});

["quotationSearch", "quotationStatusFilter", "quotationWorkflowFilter", "quotationRepFilter"].forEach(id => {
  document.getElementById(id).addEventListener("input", () => {
    if (document.body.classList.contains("mobile-quotations-sheet-open")) return;
    quotationsPage = 1;
    renderQuotations();
  });

  document.getElementById(id).addEventListener("change", () => {
    if (document.body.classList.contains("mobile-quotations-sheet-open")) return;
    quotationsPage = 1;
    renderQuotations();
  });
});

document.addEventListener("kyum-apply-quotation-filters", () => {
  quotationsPage = 1;
  renderQuotations();
});

document.getElementById("customersTableBody")?.addEventListener("click", event => {
  const action = event.target.closest?.("[data-edit],[data-delete],[data-details],[data-add-followup]");
  if (!action) return;

  const editId = action.dataset.edit;
  const deleteId = action.dataset.delete;
  const detailsId = action.dataset.details;
  const addFollowupCustomerId = action.dataset.addFollowup;

  if (editId) {
    const customer = customers.find(item => item.id === editId);
    if (customer) openCustomerDialog(customer);
    return;
  }

  if (deleteId) {
    deleteCustomer(deleteId);
    return;
  }

  if (detailsId) {
    showCustomerDetails(detailsId);
    return;
  }

  if (addFollowupCustomerId) {
    openFollowupDialog(addFollowupCustomerId);
  }
});

document.getElementById("exportFollowupsPdfBtn")?.addEventListener("click", event => runFilteredListPdf(event.currentTarget, followupReportConfig, false));
document.getElementById("sendFollowupsWhatsappPdfBtn")?.addEventListener("click", event => runFilteredListPdf(event.currentTarget, followupReportConfig, true));
document.getElementById("exportQuotationsPdfBtn")?.addEventListener("click", event => runFilteredListPdf(event.currentTarget, quotationReportConfig, false));
document.getElementById("sendQuotationsWhatsappPdfBtn")?.addEventListener("click", event => runFilteredListPdf(event.currentTarget, quotationReportConfig, true));

document.getElementById("followupsTableBody").addEventListener("click", event => {
  const editId = event.target.dataset.editFollowup;
  const deleteId = event.target.dataset.deleteFollowup;

  if (editId) {
    const item = followups.find(followup => followup.id === editId);
    if (item) openFollowupDialog(null, item);
  }

  if (deleteId) deleteFollowup(deleteId);
});

window.addEventListener("kyum-sales-invoice-created", async () => {
  try {
    await window.QuotationsService?.invalidateCache?.();
    quotationsLoaded = false;
    await loadQuotationsFromSupabase(true);
  } catch (error) {
    console.error("Quotation invoice workflow refresh failed:", error);
  }
});

document.getElementById("quotationsTableBody").addEventListener("click", event => {
  const editId = event.target.dataset.editQuotation;
  const deleteId = event.target.dataset.deleteQuotation;
  const createInstallationId = event.target.dataset.createInstallationFromQuotation;
  const openInstallationRequestId = event.target.dataset.openInstallationRequest;
  const createInvoiceQuotationId = event.target.dataset.createInvoiceFromQuotation;
  const openSalesInvoiceId = event.target.dataset.openSalesInvoice;

  if (editId) {
    const item = quotations.find(quotation => quotation.id === editId);
    if (item) openQuotationDialog(item);
  }

  if (deleteId) deleteQuotation(deleteId);

  if (createInstallationId) {
    const item = quotations.find(quotation => quotation.id === createInstallationId);
    if (!item || canonicalQuotationStatus(item.status) !== "مقبول" || item.installationRequestId) return;
    const detail = { quotationId: item.id, customerId: item.customerId, customerOrderNumber: item.customerOrderNumber || "" };
    if (window.KYUMInstallationsModule?.openFromQuotation) {
      window.KYUMInstallationsModule.openFromQuotation(detail);
    } else {
      try { sessionStorage.setItem("kyum:installation:quotation-prefill", JSON.stringify({ ...detail, createdAt: Date.now() })); } catch (_) {}
      const opened = window.KYUMNavigation?.open?.("installationRequestNew", { trustedNavigation: true });
      if (opened !== false) setTimeout(() => window.dispatchEvent(new CustomEvent("kyum-installation-create-from-quotation", { detail })), 0);
    }
  }

  if (createInvoiceQuotationId) {
    const item = quotations.find(quotation => quotation.id === createInvoiceQuotationId);
    if (!item || canonicalQuotationStatus(item.status) !== "مقبول" || item.installationRequestId || item.salesInvoiceId) return;
    const customer = customerById(item.customerId);
    window.dispatchEvent(new CustomEvent("kyum-open-unified-invoice-conversion", { detail: {
      sourceType: "quotation",
      quotationId: item.id,
      requestNumber: item.customerOrderNumber || item.code,
      customerName: customer?.name || item.customerName || "—",
      customerPhone: customer?.phone || item.customerPhone || "—",
      representativeName: item.representative || "—",
      invoiceAmount: Number(item.amount || 0),
      installationExpenses: 0,
      quotationCode: item.code || ""
    }}));
  }

  if (openSalesInvoiceId) {
    window.KYUMNavigation?.open?.("salesInvoices", { trustedNavigation: true });
  }

  if (openInstallationRequestId) {
    const opened = window.KYUMNavigation?.open?.("installationRequests", { trustedNavigation: true });
    if (opened !== false) setTimeout(() => window.dispatchEvent(new CustomEvent("kyum-installation-edit-request", { detail: { id: openInstallationRequestId } })), 0);
  }
});


document.getElementById("addRepresentativeBtn")?.addEventListener("click", () => openRepresentativeDialog());
document.getElementById("closeRepresentativeDialogBtn")?.addEventListener("click", closeRepresentativeDialog);
document.getElementById("cancelRepresentativeDialogBtn")?.addEventListener("click", closeRepresentativeDialog);
document.getElementById("representativeForm")?.addEventListener("submit", saveRepresentativeForm);

document.getElementById("closeReferenceDialogBtn")?.addEventListener("click", closeReferenceDialog);
document.getElementById("cancelReferenceDialogBtn")?.addEventListener("click", closeReferenceDialog);
document.getElementById("referenceItemForm")?.addEventListener("submit", saveReferenceForm);

document.querySelectorAll("[data-add-reference]").forEach(button => {
  button.addEventListener("click", () => openReferenceDialog(button.dataset.addReference));
});

document.getElementById("representativesTableBody")?.addEventListener("click", event => {
  const editId = event.target.dataset.editRepresentative;
  const toggleId = event.target.dataset.toggleRepresentative;
  const deleteId = event.target.dataset.deleteRepresentative;

  if (editId) {
    const record = representativeRecords.find(item => item.id === editId);
    if (record) openRepresentativeDialog(record);
    return;
  }

  if (toggleId) {
    toggleRepresentativeStatus(toggleId);
    return;
  }

  if (deleteId) {
    deleteRepresentativeRecord(deleteId);
  }
});

document.getElementById("representativesSearch")?.addEventListener(
  "input",
  renderRepresentatives
);
document.getElementById("representativesStatusFilter")?.addEventListener(
  "change",
  renderRepresentatives
);

document.getElementById("settingsView")?.addEventListener("click", event => {
  const editId = event.target.dataset.editReference;
  const deleteId = event.target.dataset.deleteReference;
  const type = event.target.dataset.referenceType;

  if (!type) return;

  if (editId) {
    const records = type === "interest" ? interestRecords : reasonRecords;
    const record = records.find(item => item.id === editId);
    if (record) openReferenceDialog(type, record);
    return;
  }

  if (deleteId) {
    deleteReferenceItem(type, deleteId);
  }
});

document.getElementById("referenceDataSectionFilter")?.addEventListener(
  "change",
  () => {
    referenceCustomersPage = 1;
    syncReferenceDataPanel();
    renderReferenceCustomers();
  }
);

["referenceCustomersSearch"]
  .forEach(id => {
    const element = document.getElementById(id);
    const eventName = element?.tagName === "INPUT" ? "input" : "change";
    element?.addEventListener(eventName, () => {
      referenceCustomersPage = 1;
      renderReferenceCustomers();
    });
  });

document.getElementById("referenceAddCustomerBtn")?.addEventListener("click", () => {
  if (!requireScreenAction("customers", "add", "لا توجد صلاحية إضافة العملاء.")) return;
  openCustomerDialog();
});


function closeRepresentativeImportDialog() { document.getElementById("representativeImportDialog")?.close(); }
function resetRepresentativeImportDialog() {
  representativeImportPreview = null; representativeImportFailedRows = [];
  const fileInput = document.getElementById("representativeImportFileInput"); if (fileInput) fileInput.value = "";
  const fileName = document.getElementById("representativeImportFileName"); if (fileName) fileName.textContent = customerT("representatives.import.noFile","No file selected");
  document.getElementById("representativeImportSummary")?.classList.add("hidden"); document.getElementById("representativeImportProgress")?.classList.add("hidden");
  const progressBar = document.getElementById("representativeImportProgressBar"); if (progressBar) progressBar.style.width = "0%";
  const body = document.getElementById("representativeImportPreviewBody"); if (body) body.innerHTML = `<tr><td colspan="7" class="empty-cell">${escapeHtml(customerT("representatives.import.previewEmpty","Choose an Excel file to preview it."))}</td></tr>`;
  const executeBtn = document.getElementById("representativeImportExecuteBtn"); if (executeBtn) executeBtn.disabled = true;
  document.getElementById("representativeImportFailedExportBtn")?.classList.add("hidden"); showDataStatus("representativeImportStatus", "");
}
function renderRepresentativeImportPreview(preview) {
  representativeImportPreview = preview; const summary = preview.summary;
  const values={representativeImportTotalCount:summary.total,representativeImportValidCount:summary.valid,representativeImportErrorCount:summary.errors,representativeImportNewCount:summary.newRepresentatives,representativeImportDuplicateCount:summary.duplicates,representativeImportExistingCount:summary.existing};
  Object.entries(values).forEach(([id,value])=>{const element=document.getElementById(id);if(element)element.textContent=String(value);}); document.getElementById("representativeImportSummary")?.classList.remove("hidden");
  const body=document.getElementById("representativeImportPreviewBody"); if(body){const previewLimit=200;const rows=preview.rows.slice(0,previewLimit);body.innerHTML=rows.map(row=>{const statusClass=row.errors.length?"danger":"success";const statusLabel=customerT(row.errors.length?"representatives.import.status.error":"representatives.import.status.new",row.errors.length?"Error":"New");return `<tr><td>${row.sourceRow}</td><td dir="ltr">${escapeHtml(row.representativeCode||"-")}</td><td>${escapeHtml(row.fullName||"-")}</td><td dir="ltr">${escapeHtml(row.phone||"-")}</td><td dir="ltr">${escapeHtml(row.email||"-")}</td><td><span class="status-badge ${statusClass}">${escapeHtml(customerT(row.isActive?"representatives.status.active":"representatives.status.inactive",row.isActive?"Active":"Suspended"))} — ${escapeHtml(statusLabel)}</span></td><td>${row.errors.length?escapeHtml(row.errors.join(" — ")):escapeHtml(customerT("representatives.import.status.ready","Ready"))}</td></tr>`;}).join("")+(preview.rows.length>previewLimit?`<tr><td colspan="7" class="empty-cell">${escapeHtml(customerT("representatives.import.previewLimited",'Only the first {limit} of {total} rows are shown to keep the interface responsive. All valid rows will be imported.',{limit:previewLimit,total:preview.rows.length}))}</td></tr>`:"");}
  const executeBtn=document.getElementById("representativeImportExecuteBtn");if(executeBtn)executeBtn.disabled=summary.valid===0;
}
async function previewRepresentativeImportFile(file) {
  if(!file)return; const fileName=document.getElementById("representativeImportFileName");if(fileName)fileName.textContent=file.name; showDataStatus("representativeImportStatus",customerT("representatives.import.reading","Reading the file and validating data..."),"info");
  try{const rows=await window.RepresentativeExcelCenter.parseImportFile(file);renderRepresentativeImportPreview(window.RepresentativeExcelCenter.buildImportPreview(rows,representativeRecords));const errors=representativeImportPreview.summary.errors;showDataStatus("representativeImportStatus",errors?customerT("representatives.import.checkedWithErrors",'{valid} valid row(s) will be imported and {errors} row(s) with errors will be skipped.',{valid:representativeImportPreview.summary.valid,errors}):customerT("representatives.import.checkedReady","The file has been validated and is ready to import."),errors?"info":"success");}
  catch(error){representativeImportPreview=null;showDataStatus("representativeImportStatus",error instanceof Error?error.message:customerT("representatives.import.error.read","Unable to read the Excel file."),"error");}
}
function openRepresentativeImportDialog(){if(!requireScreenAction("representatives","add",customerT("representatives.permission.import","You do not have permission to import sales representatives.")))return;resetRepresentativeImportDialog();document.getElementById("representativeImportDialog")?.showModal();}
document.getElementById("representativesTemplateBtn")?.addEventListener("click",()=>{if(!requireScreenAction("representatives","add",customerT("representatives.permission.template","You do not have permission to download the representative template.")))return;try{window.RepresentativeExcelCenter.downloadTemplate();}catch(error){alert(error instanceof Error?error.message:customerT("representatives.import.error.downloadTemplate","Unable to download the template."));}});
document.getElementById("representativesImportBtn")?.addEventListener("click",openRepresentativeImportDialog); document.getElementById("representativeImportChooseFileBtn")?.addEventListener("click",()=>document.getElementById("representativeImportFileInput")?.click()); document.getElementById("representativeImportFileInput")?.addEventListener("change",event=>previewRepresentativeImportFile(event.target.files?.[0]||null)); document.getElementById("representativeImportCloseBtn")?.addEventListener("click",closeRepresentativeImportDialog); document.getElementById("representativeImportCancelBtn")?.addEventListener("click",closeRepresentativeImportDialog);
document.getElementById("representativeImportFailedExportBtn")?.addEventListener("click",()=>{try{window.RepresentativeExcelCenter.exportFailedRows(representativeImportFailedRows);}catch(error){showDataStatus("representativeImportStatus",error instanceof Error?error.message:customerT("representatives.import.error.exportFailed","Unable to export failed rows."),"error");}});
document.getElementById("representativeImportExecuteBtn")?.addEventListener("click",async()=>{if(!representativeImportPreview)return;if(!requireScreenAction("representatives","add",customerT("representatives.permission.import","You do not have permission to import sales representatives.")))return;const validRows=representativeImportPreview.rows.filter(row=>!row.errors.length);const executeBtn=document.getElementById("representativeImportExecuteBtn");if(executeBtn)executeBtn.disabled=true;representativeImportFailedRows=representativeImportPreview.rows.filter(row=>row.errors.length).map(row=>({sourceRow:row.sourceRow,representativeCode:row.representativeCode,fullName:row.fullName,phone:row.phone,email:row.email,message:row.errors.join(" — ")}));document.getElementById("representativeImportProgress")?.classList.remove("hidden");try{const result=await window.RepresentativeExcelCenter.importRows(validRows,window.ReferenceDataService.saveRepresentative,(current,total)=>{const percent=total?Math.round((current/total)*100):0;const bar=document.getElementById("representativeImportProgressBar");if(bar)bar.style.width=`${percent}%`;const text=document.getElementById("representativeImportProgressText");if(text)text.textContent=`${percent}%`;const rowText=document.getElementById("representativeImportProgressRows");if(rowText)rowText.textContent=`${current} / ${total}`;if(current===total||current%25===0)showDataStatus("representativeImportStatus",customerT("representatives.import.progress",'Importing {current} of {total}...',{current,total}),"info");},{chunkSize:200});representativeImportFailedRows.push(...result.errors);document.getElementById("representativeImportFailedExportBtn")?.classList.toggle("hidden",!representativeImportFailedRows.length);referenceDataLoaded=false;await loadReferenceDataFromSupabase(true);showDataStatus("representativeImportStatus",customerT("representatives.import.complete",'Import complete: {inserted} new representative(s), {failed} failed.',{inserted:result.inserted,failed:result.failed}),result.failed?"error":"success");if(!result.failed)setTimeout(closeRepresentativeImportDialog,900);}catch(error){showDataStatus("representativeImportStatus",error instanceof Error?error.message:customerT("representatives.import.error.execute","Unable to complete the import."),"error");}finally{if(executeBtn)executeBtn.disabled=false;}});

function closeCustomerImportDialog() {
  document.getElementById("customerImportDialog")?.close();
}

function customerImportMessage(message) {
  const value = String(message || "");
  const known = {
    "عميل موجود": "customerImport.status.existingCustomer",
    "جاهز": "customerImport.status.ready",
    "code مطلوب": "customerImport.error.codeRequired",
    "name مطلوب": "customerImport.error.nameRequired",
    "mobile غير صالح": "customerImport.error.mobileInvalid",
    "mobile مكرر داخل الملف": "customerImport.error.mobileDuplicateFile",
    "code مكرر داخل الملف": "customerImport.error.codeDuplicateFile"
  };
  if (known[value]) return l1T(known[value]);
  return window.PetatoeLocalization?.translateMessage?.(value) || value;
}
function customerImportErrorList(row) {
  return (Array.isArray(row?.errors) ? row.errors : []).map(customerImportMessage).join(" — ");
}

function resetCustomerImportDialog() {
  customerImportPreview = null;
  customerImportFile = null;
  customerImportFailedRows = [];
  customerImportOverrideAuditId = null;
  document.getElementById("customerImportResult")?.classList.add("hidden");
  const decisionNotice = document.getElementById("customerImportDecisionNotice");
  if (decisionNotice) { decisionNotice.classList.add("hidden"); decisionNotice.textContent = ""; }
  const fileInput = document.getElementById("customerImportFileInput");
  if (fileInput) fileInput.value = "";
  const fileName = document.getElementById("customerImportFileName");
  if (fileName) fileName.textContent = l1T("customerImport.noFile");
  document.getElementById("customerImportSummary")?.classList.add("hidden");
  const body = document.getElementById("customerImportPreviewBody");
  if (body) body.innerHTML = `<tr><td colspan="7" class="empty-cell">${escapeHtml(l1T("customerImport.preview.empty"))}</td></tr>`;
  const executeBtn = document.getElementById("customerImportExecuteBtn");
  if (executeBtn) executeBtn.disabled = true;
  showDataStatus("customerImportStatus", "");
  document.getElementById("customerImportProgress")?.classList.add("hidden");
  const progressBar = document.getElementById("customerImportProgressBar"); if (progressBar) progressBar.style.width = "0%";
  const progressText = document.getElementById("customerImportProgressText"); if (progressText) progressText.textContent = "0%";
  const progressRows = document.getElementById("customerImportProgressRows"); if (progressRows) progressRows.textContent = "0 / 0";
  const progressSuccess = document.getElementById("customerImportProgressSuccess"); if (progressSuccess) progressSuccess.textContent = "0";
  const progressFailed = document.getElementById("customerImportProgressFailed"); if (progressFailed) progressFailed.textContent = "0";
  const progressRemaining = document.getElementById("customerImportProgressRemaining"); if (progressRemaining) progressRemaining.textContent = "0";
  const controls = document.querySelector("#customerImportDialog .customer-import-controls"); if (controls) controls.scrollTop = 0;
  const failedExportBtn = document.getElementById("customerImportFailedExportBtn"); if (failedExportBtn) failedExportBtn.classList.add("hidden");
}

function renderCustomerImportPreview(preview) {
  customerImportPreview = preview;
  const summary = preview.summary;
  const values = {
    customerImportTotalCount: summary.total,
    customerImportValidCount: summary.valid,
    customerImportErrorCount: summary.errors,
    customerImportNewCount: summary.newCustomers,
    customerImportExistingCount: summary.existingCustomers,
    customerImportDuplicateCount: summary.duplicates
  };
  Object.entries(values).forEach(([id, value]) => { const element = document.getElementById(id); if (element) element.textContent = String(value); });
  document.getElementById("customerImportSummary")?.classList.remove("hidden");

  customerImportFailedRows = preview.rows.filter(row => row.errors.length).map(row => ({
    sourceRow: row.sourceRow, customerNumber: row.customerNumber, name: row.name,
    address: row.address, phone: row.phone, message: customerImportErrorList(row)
  }));
  const failedExportBtn = document.getElementById("customerImportFailedExportBtn");
  if (failedExportBtn) {
    failedExportBtn.classList.toggle("hidden", !customerImportFailedRows.length);
    failedExportBtn.textContent = customerImportFailedRows.length
      ? l1T("customerImport.downloadFailedCount", { count: customerImportFailedRows.length })
      : l1T("customerImport.downloadFailed");
  }

  const body = document.getElementById("customerImportPreviewBody");
  if (body) {
    const previewLimit = 200;
    const visibleRows = preview.rows.slice(0, previewLimit);
    body.innerHTML = visibleRows.map(row => {
      const statusLabel = row.status === "error" ? l1T("customerImport.status.error") : row.status === "existing" ? l1T("customerImport.status.existing") : l1T("customerImport.status.new");
      const statusClass = row.status === "error" ? "danger" : row.status === "existing" ? "warning" : "success";
      const note = row.statusNote ? customerImportMessage(row.statusNote) : (row.errors.length ? customerImportErrorList(row) : l1T("customerImport.status.ready"));
      return `<tr><td>${row.sourceRow}</td><td>${escapeHtml(row.customerNumber || "-")}</td><td>${escapeHtml(row.name || "-")}</td><td>${escapeHtml(row.address || "-")}</td><td dir="ltr">${escapeHtml(row.phone || "-")}</td><td><span class="status-badge ${statusClass}">${escapeHtml(statusLabel)}</span></td><td>${escapeHtml(note)}</td></tr>`;
    }).join("") + (preview.rows.length > previewLimit ? `<tr><td colspan="7" class="empty-cell">${escapeHtml(l1T("customerImport.preview.limited", { limit: previewLimit, total: preview.rows.length }))}</td></tr>` : "");
  }

  const normalImportCount = preview.rows.filter(row => !row.errors.length && !row.previouslyUploaded && !customerImportIsDuplicate(row)).length;
  const eligibleCount = customerImportOverrideRows(preview.rows).length;
  const duplicateOrExistingCount = preview.rows.filter(customerImportIsDuplicate).length;
  const hardErrorCount = preview.rows.filter(row => customerImportOverrideClassification(row).hardErrors.length > 0).length;

  const executeBtn = document.getElementById("customerImportExecuteBtn");
  if (executeBtn) {
    executeBtn.disabled = normalImportCount === 0;
    executeBtn.textContent = normalImportCount > 0 ? l1T("customerImport.executeCount", { count: normalImportCount }) : l1T("customerImport.noNewRows");
    executeBtn.title = normalImportCount > 0 ? "" : l1T("customerImport.noNewRowsTitle");
  }

  const overrideBtn = document.getElementById("customerImportOverrideBtn");
  if (overrideBtn) {
    const isSuperAdmin = currentRole() === "super_admin";
    overrideBtn.classList.toggle("hidden", !isSuperAdmin);
    overrideBtn.disabled = !isSuperAdmin || eligibleCount === 0;
    overrideBtn.textContent = eligibleCount > 0 ? l1T("customerImport.override.count", { count: eligibleCount }) : l1T("customerImport.override.none");
    overrideBtn.title = eligibleCount > 0 ? l1T("customerImport.override.passwordRequired") : l1T("customerImport.override.noneTitle");
  }

  const decisionNotice = document.getElementById("customerImportDecisionNotice");
  if (decisionNotice) {
    decisionNotice.classList.remove("hidden");
    if (normalImportCount > 0) decisionNotice.textContent = l1T("customerImport.decision.normal", { normal: normalImportCount, duplicate: duplicateOrExistingCount, hard: hardErrorCount });
    else if (eligibleCount > 0 && currentRole() === "super_admin") decisionNotice.textContent = l1T("customerImport.decision.override", { count: eligibleCount });
    else decisionNotice.textContent = l1T("customerImport.decision.none");
  }
}

async function previewCustomerImportFile(file) {
  if (!file) return;
  customerImportFile = file;
  const fileName = document.getElementById("customerImportFileName"); if (fileName) fileName.textContent = file.name;
  showDataStatus("customerImportStatus", l1T("customerImport.reading"), "info");
  try {
    const rows = await window.CustomerExcelCenter.parseImportFile(file);
    const preview = window.CustomerExcelCenter.buildImportPreview(rows, { customers });
    renderCustomerImportPreview(preview);
    showDataStatus("customerImportStatus", preview.summary.errors
      ? l1T("customerImport.checkedWithErrors", { valid: preview.summary.valid, errors: preview.summary.errors })
      : l1T("customerImport.checkedReady"), preview.summary.errors ? "info" : "success");
  } catch (error) {
    customerImportPreview = null;
    showDataStatus("customerImportStatus", error instanceof Error ? customerImportMessage(error.message) : l1T("customerImport.error.read"), "error");
  }
}

function openCustomerImportDialog() {
  if (!requireScreenAction("customers", "add", l1T("customerImport.permission.import"))) return;
  resetCustomerImportDialog();
  document.getElementById("customerImportDialog")?.showModal();
}

document.getElementById("customersImportBtn")?.addEventListener("click", openCustomerImportDialog);
document.getElementById("referenceCustomersImportBtn")?.addEventListener("click", openCustomerImportDialog);

document.getElementById("customerImportChooseFileBtn")?.addEventListener("click", () => {
  document.getElementById("customerImportFileInput")?.click();
});

document.getElementById("customerImportFileInput")?.addEventListener("change", event => {
  previewCustomerImportFile(event.target.files?.[0] || null);
});

document.getElementById("customerImportCloseBtn")?.addEventListener("click", closeCustomerImportDialog);
document.getElementById("customerImportCancelBtn")?.addEventListener("click", closeCustomerImportDialog);

function customerImportIsDuplicate(row) {
  const messages = Array.isArray(row?.errors) ? row.errors : [];
  return messages.some(message => /مكرر|مرفوع مسبقًا|مسجل بالفعل/.test(String(message || "")));
}

function customerImportOverrideClassification(row) {
  const errors = Array.isArray(row?.errors) ? row.errors : [];
  if (!errors.length || customerImportIsDuplicate(row)) {
    return { eligible: false, duplicate: customerImportIsDuplicate(row), hardErrors: [], softErrors: [] };
  }

  const hardPatterns = [
    /اسم العميل مطلوب/,
    /التصنيف يجب/,
    /المندوب غير مسجل/,
    /مجال اهتمام غير مسجل/
  ];
  const hardErrors = errors.filter(message => hardPatterns.some(pattern => pattern.test(String(message || ""))));
  const softErrors = errors.filter(message => !hardErrors.includes(message));
  return {
    eligible: softErrors.length > 0 && hardErrors.length === 0,
    duplicate: false,
    hardErrors,
    softErrors
  };
}

function customerImportOverrideRows(rows = []) {
  return rows.filter(row => customerImportOverrideClassification(row).eligible);
}

function customerImportSanitizeOverrideRow(row) {
  const classification = customerImportOverrideClassification(row);
  const invalidPhone = classification.softErrors.some(message => /رقم الجوال غير صالح/.test(String(message || "")));
  return {
    ...row,
    phone: invalidPhone ? null : row.phone,
    contactPersonName: row.contactPersonName || "",
    errors: [],
    adminOverride: true,
    adminOverrideWarnings: [...classification.softErrors]
  };
}

function closeCustomerImportOverrideDialog() {
  const dialog = document.getElementById("customerImportOverrideDialog");
  if (dialog?.open) dialog.close();
  const password = document.getElementById("customerImportOverridePassword");
  if (password) password.value = "";
  showDataStatus("customerImportOverrideStatus", "");
}

function openCustomerImportOverrideDialog() {
  if (currentRole() !== "super_admin" || !customerImportPreview) return;
  const eligible = customerImportOverrideRows(customerImportPreview.rows);
  if (!eligible.length) return;
  const duplicateCount = customerImportPreview.rows.filter(customerImportIsDuplicate).length;
  const hardCount = customerImportPreview.rows.filter(row => customerImportOverrideClassification(row).hardErrors.length > 0).length;
  const validCount = customerImportPreview.rows.filter(row => !row.errors.length).length;
  const summary = document.getElementById("customerImportOverrideSummary");
  if (summary) {
    summary.innerHTML = `<strong>${escapeHtml(l1T("customerImport.override.summaryTitle"))}</strong>
      <span>${escapeHtml(l1T("customerImport.override.validRows", { count: validCount }))}</span>
      <span>${escapeHtml(l1T("customerImport.override.warningRows", { count: eligible.length }))}</span>
      <span>${escapeHtml(l1T("customerImport.override.duplicateRows", { count: duplicateCount }))}</span>
      <span>${escapeHtml(l1T("customerImport.override.hardRows", { count: hardCount }))}</span>`;
  }
  document.getElementById("customerImportOverrideDialog")?.showModal();
  setTimeout(() => document.getElementById("customerImportOverridePassword")?.focus(), 50);
}

async function finalizeCustomerImportOverrideAudit(auditId, result, overrideRowsCount, status = "completed") {
  if (!auditId) return;
  const { data, error } = await window.customerSupabase.rpc("finalize_admin_import_override", {
    p_audit_id: auditId,
    p_status: status,
    p_inserted_rows: Number(result?.inserted || 0),
    p_updated_rows: Number(result?.updated || 0),
    p_skipped_rows: Number(result?.skipped || 0),
    p_failed_rows: Number(result?.failed || 0),
    p_override_rows: Number(overrideRowsCount || 0)
  });
  if (error || data !== true) {
    throw new Error(error?.message || l1T("customerImport.override.error.finalize"));
  }
}

function renderCustomerImportResult(result, { override = false, overrideRowsCount = 0, auditFinalized = false } = {}) {
  const panel = document.getElementById("customerImportResult");
  if (!panel) return;
  const savedCustomers = Number(result?.inserted || 0) + Number(result?.updated || 0);
  const failed = Number(result?.failed || 0);
  const skipped = Number(result?.skipped || 0);
  panel.classList.remove("hidden");
  panel.innerHTML = `<strong>${escapeHtml(l1T(failed ? "customerImport.result.withNotes" : "customerImport.result.saved"))}</strong>
    <span>${escapeHtml(l1T("customerImport.result.savedCount", { count: savedCustomers }))}</span>
    ${override ? `<span>${escapeHtml(l1T("customerImport.result.overrideCount", { count: overrideRowsCount }))}</span>` : ""}
    <span>${escapeHtml(l1T("customerImport.result.skipped", { count: skipped }))}</span>
    <span>${escapeHtml(l1T("customerImport.result.failed", { count: failed }))}</span>
    ${override ? `<span>${escapeHtml(l1T(auditFinalized ? "customerImport.result.auditClosed" : "customerImport.result.auditNotClosed"))}</span>` : ""}`;
}

async function executeCustomerImport({ override = false, auditId = null } = {}) {
  if (!customerImportPreview) return;
  const mode = document.getElementById("customerImportMode")?.value || "new_only";
  document.getElementById("customerImportResult")?.classList.add("hidden");

  if (!requireScreenAction("customers", "add", l1T("customerImport.permission.import"))) return;
  if (mode === "upsert" &&
      !requireScreenAction("customers", "edit", l1T("customerImport.permission.update"))) {
    return;
  }

  const normalRows = customerImportPreview.rows.filter(row => !row.errors.length && !row.previouslyUploaded);
  const overrideRows = override
    ? customerImportOverrideRows(customerImportPreview.rows).map(customerImportSanitizeOverrideRow)
    : [];
  const importRows = [...normalRows, ...overrideRows].filter(row => !customerImportIsDuplicate(row));
  if (!importRows.length) {
    showDataStatus(
      "customerImportStatus",
      override
        ? l1T("customerImport.execute.noOverrideRows")
        : l1T("customerImport.execute.noRows"),
      "info"
    );
    const notice = document.getElementById("customerImportDecisionNotice");
    if (notice) {
      notice.classList.remove("hidden");
      notice.textContent = l1T("customerImport.execute.nothingSent");
    }
    return;
  }
  const executeBtn = document.getElementById("customerImportExecuteBtn");
  const overrideBtn = document.getElementById("customerImportOverrideBtn");
  if (executeBtn) executeBtn.disabled = true;
  if (overrideBtn) overrideBtn.disabled = true;

  try {
    customerImportFailedRows = customerImportPreview.rows
      .filter(row => row.errors.length && !overrideRows.some(item => item.sourceRow === row.sourceRow))
      .map(row => ({
        sourceRow: row.sourceRow,
        customerNumber: row.customerNumber,
        name: row.name,
        address: row.address,
        phone: row.phone,
        message: row.errors.join(" — ")
      }));
    const progressPanel = document.getElementById("customerImportProgress");
    progressPanel?.classList.remove("hidden");
    const controlsPanel = document.querySelector("#customerImportDialog .customer-import-controls");
    if (controlsPanel) controlsPanel.scrollTo({ top: 0, behavior: "smooth" });
    const initialRemaining = document.getElementById("customerImportProgressRemaining");
    if (initialRemaining) initialRemaining.textContent = String(importRows.length);
    const initialSuccess = document.getElementById("customerImportProgressSuccess");
    if (initialSuccess) initialSuccess.textContent = "0";
    const initialFailed = document.getElementById("customerImportProgressFailed");
    if (initialFailed) initialFailed.textContent = "0";
    const initialProgressBar = document.getElementById("customerImportProgressBar");
    if (initialProgressBar) initialProgressBar.style.width = "0%";
    const initialProgressText = document.getElementById("customerImportProgressText");
    if (initialProgressText) initialProgressText.textContent = "0%";
    showDataStatus(
      "customerImportStatus",
      l1T("customerImport.progress.start", { total: importRows.length }),
      "info"
    );
    progressPanel?.scrollIntoView({ behavior: "smooth", block: "nearest" });

    const result = await window.CustomersService.importCustomers(
      importRows,
      mode,
      (current, total, _row, progressResults = {}, batch = {}) => {
        const percent = total ? Math.round((current / total) * 100) : 0;
        const progressBar = document.getElementById("customerImportProgressBar");
        if (progressBar) progressBar.style.width = `${percent}%`;
        const progressText = document.getElementById("customerImportProgressText");
        if (progressText) progressText.textContent = `${percent}%`;
        const progressRows = document.getElementById("customerImportProgressRows");
        if (progressRows) progressRows.textContent = `${current} / ${total}`;

        const successCount = Number(progressResults.inserted || 0)
          + Number(progressResults.updated || 0);
        const failedCount = Number(progressResults.failed || 0);

        const progressSuccess = document.getElementById("customerImportProgressSuccess");
        if (progressSuccess) progressSuccess.textContent = String(successCount);
        const progressFailed = document.getElementById("customerImportProgressFailed");
        if (progressFailed) progressFailed.textContent = String(failedCount);
        const progressRemaining = document.getElementById("customerImportProgressRemaining");
        if (progressRemaining) progressRemaining.textContent = String(Math.max(0, total - current));

        const batchLabel = batch.totalBatches
          ? l1T("customerImport.progress.batch", { index: batch.batchIndex, total: batch.totalBatches, size: batch.batchSize })
          : "";
        showDataStatus(
          "customerImportStatus",
          l1T("customerImport.progress.uploading", { current, total, percent, batch: batchLabel }),
          "info"
        );
      },
      { batchSize: 200, adminOverride: override }
    );

    customerImportFailedRows = [...customerImportFailedRows, ...(result.errors || [])];
    const failedExportBtn = document.getElementById("customerImportFailedExportBtn");
    if (failedExportBtn) {
      failedExportBtn.classList.toggle("hidden", !customerImportFailedRows.length);
      failedExportBtn.textContent = customerImportFailedRows.length
        ? l1T("customerImport.downloadFailedCount", { count: customerImportFailedRows.length })
        : l1T("customerImport.downloadFailed");
    }
    await loadCustomersFromSupabase(true);
    renderReferenceCustomers();

    let auditFinalized = false;
    if (override && auditId) {
      try {
        await finalizeCustomerImportOverrideAudit(
          auditId,
          result,
          overrideRows.length,
          result.failed ? "completed_with_errors" : "completed"
        );
        auditFinalized = true;
      } catch (auditError) {
        console.error("Import override audit finalization failed:", auditError);
      }
    }

    const completedProgressBar = document.getElementById("customerImportProgressBar");
    if (completedProgressBar) completedProgressBar.style.width = "100%";
    const completedProgressText = document.getElementById("customerImportProgressText");
    if (completedProgressText) completedProgressText.textContent = "100%";
    const completedProgressRows = document.getElementById("customerImportProgressRows");
    if (completedProgressRows) completedProgressRows.textContent = `${importRows.length} / ${importRows.length}`;
    const completedRemaining = document.getElementById("customerImportProgressRemaining");
    if (completedRemaining) completedRemaining.textContent = "0";

    renderCustomerImportResult(result, {
      override,
      overrideRowsCount: overrideRows.length,
      auditFinalized
    });
    document.getElementById("customerImportResult")?.scrollIntoView({ behavior: "smooth", block: "nearest" });
    showDataStatus(
      "customerImportStatus",
      l1T("customerImport.complete", { inserted: Number(result.inserted || 0), updated: Number(result.updated || 0), skipped: Number(result.skipped || 0), failed: Number(result.failed || 0), override: override ? l1T("customerImport.completeOverride", { count: overrideRows.length }) : "" }),
      result.failed ? "error" : "success"
    );
  } catch (error) {
    if (override && auditId) {
      try {
        await finalizeCustomerImportOverrideAudit(auditId, { failed: importRows.length }, overrideRows.length, "failed");
      } catch (auditError) {
        console.error("Failed import audit finalization skipped:", auditError);
      }
    }
    showDataStatus(
      "customerImportStatus",
      error instanceof Error ? customerImportMessage(error.message) : l1T("customerImport.error.execute"),
      "error"
    );
  } finally {
    if (executeBtn) executeBtn.disabled = false;
    if (overrideBtn) overrideBtn.disabled = false;
  }
}

document.getElementById("customerImportExecuteBtn")?.addEventListener("click", event => {
  event.preventDefault();
  void executeCustomerImport();
});
document.getElementById("customerImportOverrideBtn")?.addEventListener("click", openCustomerImportOverrideDialog);
document.getElementById("customerImportOverrideCloseBtn")?.addEventListener("click", closeCustomerImportOverrideDialog);
document.getElementById("customerImportOverrideCancelBtn")?.addEventListener("click", closeCustomerImportOverrideDialog);

document.getElementById("customerImportOverrideForm")?.addEventListener("submit", async event => {
  event.preventDefault();
  if (currentRole() !== "super_admin") {
    showDataStatus("customerImportOverrideStatus", l1T("customerImport.override.superAdminOnly"), "error");
    return;
  }
  const password = document.getElementById("customerImportOverridePassword")?.value || "";
  if (!password) {
    showDataStatus("customerImportOverrideStatus", l1T("customerImport.override.passwordMissing"), "error");
    return;
  }
  const confirmBtn = document.getElementById("customerImportOverrideConfirmBtn");
  if (confirmBtn) confirmBtn.disabled = true;
  showDataStatus("customerImportOverrideStatus", l1T("customerImport.override.verifying"), "info");
  try {
    const eligible = customerImportOverrideRows(customerImportPreview?.rows || []);
    const duplicates = (customerImportPreview?.rows || []).filter(customerImportIsDuplicate).length;

    const { data: userData, error: userError } = await window.customerSupabase.auth.getUser();
    if (userError || !userData?.user?.email) {
      throw new Error(userError?.message || l1T("customerImport.override.error.email"));
    }

    const currentUserId = userData.user.id;
    const currentEmail = userData.user.email;

    const { data: reauthData, error: reauthError } = await window.customerSupabase.auth.signInWithPassword({
      email: currentEmail,
      password
    });

    if (reauthError || !reauthData?.user) {
      throw new Error(l1T("customerImport.override.error.password"));
    }

    if (reauthData.user.id !== currentUserId) {
      throw new Error(l1T("customerImport.override.error.sessionChanged"));
    }

    const { data: auditId, error: auditError } = await window.customerSupabase.rpc(
      "begin_admin_import_override",
      {
        p_file_name: customerImportFile?.name || "",
        p_total_rows: Number(customerImportPreview?.summary?.total || 0),
        p_override_rows: Number(eligible.length || 0),
        p_duplicate_rows: Number(duplicates || 0)
      }
    );

    if (auditError || !auditId) {
      throw new Error(auditError?.message || l1T("customerImport.override.error.audit"));
    }

    customerImportOverrideAuditId = auditId;
    closeCustomerImportOverrideDialog();
    await executeCustomerImport({ override: true, auditId: customerImportOverrideAuditId });
  } catch (error) {
    showDataStatus("customerImportOverrideStatus", error instanceof Error ? customerImportMessage(error.message) : l1T("customerImport.override.error.verify"), "error");
  } finally {
    if (confirmBtn) confirmBtn.disabled = false;
  }
});

document.getElementById("customerImportFailedExportBtn")?.addEventListener("click", () => {
  try {
    window.CustomerExcelCenter.exportFailedRows(customerImportFailedRows);
  } catch (error) {
    showDataStatus("customerImportStatus", error instanceof Error ? customerImportMessage(error.message) : l1T("customerImport.error.exportFailed"), "error");
  }
});

document.getElementById("referenceCustomersExportBtn")?.addEventListener("click", () => {
  if (!requireScreenAction("customers", "export", l1T("customerImport.permission.export"))) return;

  try {
    const filteredRows = filteredReferenceCustomers();
    const exportedCount = window.CustomerExcelCenter.exportCustomers(
      filteredRows,
      { filtered: filteredRows.length !== customers.length }
    );

    showDataStatus(
      "referenceCustomersStatus",
      l1T("customerImport.export.success", { count: exportedCount }),
      "success"
    );
  } catch (error) {
    showDataStatus(
      "referenceCustomersStatus",
      error instanceof Error ? customerImportMessage(error.message) : l1T("customerImport.export.error"),
      "error"
    );
  }
});

function downloadCustomerImportTemplate() {
  if (!requireScreenAction("customers", "export", l1T("customerImport.permission.template"))) return;
  try {
    window.CustomerExcelCenter.downloadTemplate();
    showDataStatus("customersStatus", l1T("customerImport.template.success"), "success");
  } catch (error) {
    showDataStatus("customersStatus", error instanceof Error ? customerImportMessage(error.message) : l1T("customerImport.template.error"), "error");
  }
}

document.getElementById("customersTemplateBtn")?.addEventListener("click", downloadCustomerImportTemplate);

document.getElementById("referenceCustomersTemplateBtn")?.addEventListener("click", () => {
  if (!requireScreenAction("customers", "export", l1T("customerImport.permission.template"))) return;

  try {
    window.CustomerExcelCenter.downloadTemplate();
    showDataStatus(
      "referenceCustomersStatus",
      l1T("customerImport.template.success"),
      "success"
    );
  } catch (error) {
    showDataStatus(
      "referenceCustomersStatus",
      error instanceof Error ? customerImportMessage(error.message) : l1T("customerImport.template.error"),
      "error"
    );
  }
});

document.getElementById("referenceCustomersPrevPage")?.addEventListener("click", () => {
  if (referenceCustomersPage > 1) {
    referenceCustomersPage -= 1;
    renderReferenceCustomers();
  }
});

document.getElementById("referenceCustomersNextPage")?.addEventListener("click", () => {
  const pageCount = Math.max(
    1,
    Math.ceil(filteredReferenceCustomers().length / REFERENCE_CUSTOMERS_PAGE_SIZE)
  );
  if (referenceCustomersPage < pageCount) {
    referenceCustomersPage += 1;
    renderReferenceCustomers();
  }
});

document.getElementById("referenceCustomersTableBody")?.addEventListener("click", event => {
  const detailsId = event.target.closest("[data-reference-customer-details]")?.dataset.referenceCustomerDetails;
  const editId = event.target.closest("[data-reference-customer-edit]")?.dataset.referenceCustomerEdit;
  const deleteId = event.target.closest("[data-reference-customer-delete]")?.dataset.referenceCustomerDelete;
  const customer = customers.find(item => item.id === (detailsId || editId || deleteId));
  if (!customer) return;

  if (detailsId) {
    showCustomerDetails(customer);
    return;
  }

  if (editId) {
    if (!requireScreenAction("customers", "edit", l1T("customers.permission.edit"))) return;
    openCustomerDialog(customer);
    return;
  }

  if (deleteId) {
    if (!requireScreenAction("customers", "delete", l1T("customers.permission.delete"))) return;
    deleteCustomer(customer.id);
  }
});

window.addEventListener("customer-auth-ready", async () => {
  window.DailyActivityService?.startHeartbeat?.();

  // Dashboard certification: startup must be cache-first. A forced network
  // reconciliation here bypassed IndexedDB on a cold offline launch and left
  // the dashboard arrays empty. Each domain service now returns cached data
  // immediately and performs Delta Sync in the background when online.
  await Promise.allSettled([
    loadReferenceDataFromSupabase(false),
    loadCustomersFromSupabase(false),
    loadFollowupsFromSupabase(false),
    loadQuotationsFromSupabase(false)
  ]);

  populateSecurityOptions();
  renderDashboard();
  await loadDailyOperations(false);

  const profile = window.CustomerAuth?.getState?.().profile;
  if (window.CustomerPermissions?.canScreen?.("dailyOperations", "view")
      && !window.CustomerPermissions?.canScreen?.("dashboard", "view")) {
    switchView("dailyOperations");
  }
});


document.getElementById("customersPrevPage")?.addEventListener("click", () => {
  if (customersPage > 1) {
    customersPage -= 1;
    renderCustomers();
  }
});

document.getElementById("customersNextPage")?.addEventListener("click", () => {
  const pageCount = Math.max(1, Math.ceil(filteredCustomers().length / CUSTOMERS_PAGE_SIZE));
  if (customersPage < pageCount) {
    customersPage += 1;
    renderCustomers();
  }
});


document.getElementById("followupsPrevPage")?.addEventListener("click", () => {
  if (followupsPage > 1) {
    followupsPage -= 1;
    renderFollowups();
  }
});

document.getElementById("followupsNextPage")?.addEventListener("click", () => {
  const pageCount = Math.max(1, Math.ceil(filteredFollowups().length / FOLLOWUPS_PAGE_SIZE));
  if (followupsPage < pageCount) {
    followupsPage += 1;
    renderFollowups();
  }
});


document.getElementById("quotationsPrevPage")?.addEventListener("click", () => {
  if (quotationsPage > 1) {
    quotationsPage -= 1;
    renderQuotations();
  }
});

document.getElementById("quotationsNextPage")?.addEventListener("click", () => {
  const pageCount = Math.max(
    1,
    Math.ceil(filteredQuotations().length / QUOTATIONS_PAGE_SIZE)
  );

  if (quotationsPage < pageCount) {
    quotationsPage += 1;
    renderQuotations();
  }
});


document.getElementById("refreshDailyPerformanceBtn")?.addEventListener(
  "click",
  () => loadDailyPerformanceReport(true)
);
document.getElementById("exportDailyPerformancePdfBtn")?.addEventListener(
  "click",
  exportDailyPerformancePdf
);
document.getElementById("sendDailyPerformanceWhatsappPdfBtn")?.addEventListener(
  "click",
  sendDailyPerformanceWhatsappPdf
);
document.getElementById("resetDailyPerformanceFiltersBtn")?.addEventListener(
  "click",
  resetDailyPerformanceFilters
);
document.getElementById("dailyPerformanceDate")?.addEventListener(
  "change",
  () => loadDailyPerformanceReport(true)
);
document.getElementById("dailyPerformanceRepresentativeFilter")?.addEventListener(
  "change",
  renderDailyPerformanceReport
);
document.getElementById("dailyPerformanceDetailSelector")?.addEventListener(
  "change",
  event => {
    dailyPerformanceDetailType = event.target.value;
    if (dailyPerformanceDetailType === "tasks") resetDailyTasksReportView();
    else renderDailyPerformanceDetail();
  }
);

document.getElementById("dailyActivityEmployeeFilter")?.addEventListener(
  "change",
  () => {
    dailyActivityReportRequested = false;
    renderDailyActivityTimeline();
  }
);
document.getElementById("dailyActivityTypeFilter")?.addEventListener(
  "change",
  () => {
    dailyActivityReportRequested = false;
    renderDailyActivityTimeline();
  }
);
document.getElementById("showDailyActivityReportBtn")?.addEventListener(
  "click",
  () => {
    const employee = document.getElementById("dailyActivityEmployeeFilter")?.value || "";
    if (!employee) {
      showDataStatus("dailyPerformanceStatus", l1T("dailyPerformance.error.chooseTimelineEmployee"), "error");
      return;
    }
    dailyActivityReportRequested = true;
    showDataStatus("dailyPerformanceStatus", "");
    renderDailyActivityTimeline();
  }
);
document.getElementById("exportDailyActivityPdfBtn")?.addEventListener("click", exportDailyActivityPdf);
document.getElementById("sendDailyActivityWhatsappPdfBtn")?.addEventListener("click", sendDailyActivityWhatsappPdf);
document.getElementById("dailyTasksEmployeeFilter")?.addEventListener(
  "change",
  resetDailyTasksReportView
);
document.getElementById("showDailyTasksReportBtn")?.addEventListener(
  "click",
  () => {
    const employee = document.getElementById("dailyTasksEmployeeFilter")?.value || "";
    if (!employee) {
      showDataStatus("dailyPerformanceStatus", l1T("dailyPerformance.error.chooseTasksEmployee"), "error");
      return;
    }
    dailyTasksReportRequested = true;
    showDataStatus("dailyPerformanceStatus", "");
    renderDailyPerformanceDetail();
  }
);

document.getElementById("endDailyWorkBtn")?.addEventListener("click", async () => {
  if (!confirm(l1T("dailyOperations.session.endConfirm"))) return;

  const button = document.getElementById("endDailyWorkBtn");
  button.disabled = true;

  try {
    await window.DailyActivityService.endDay();
    await renderCurrentDailySession();
    showDataStatus(
      "dailyOperationsStatus",
      l1T("dailyOperations.session.ended"),
      "success"
    );
  } catch (error) {
    showDataStatus(
      "dailyOperationsStatus",
      error instanceof Error ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message) : l1T("dailyOperations.session.endError"),
      "error"
    );
    button.disabled = false;
  }
});

document.getElementById("refreshDailyAlertsBtn")?.addEventListener(
  "click",
  () => loadDailyAlerts(true)
);
["dailyAlertsStatusFilter", "dailyAlertsRepresentativeFilter"].forEach(id => {
  document.getElementById(id)?.addEventListener("change", renderDailyAlerts);
});
document.getElementById("dailyAlertsList")?.addEventListener("click", event => {
  const alertId = event.target.dataset.alertId;
  const actionType = event.target.dataset.alertAction;
  if (alertId && actionType) openDailyAlertAction(alertId, actionType);
});

["closeDailyAlertActionDialogBtn","cancelDailyAlertActionBtn"].forEach(id => {
  document.getElementById(id)?.addEventListener(
    "click",
    closeDailyAlertActionDialog
  );
});

document.getElementById("dailyAlertActionForm")?.addEventListener(
  "submit",
  async event => {
    event.preventDefault();
    if (!dailyAlertPendingAction) return;

    const submitButton = event.currentTarget.querySelector('[type="submit"]');
    submitButton.disabled = true;

    try {
      await window.DailyAlertsService.act(
        dailyAlertPendingAction.alertId,
        dailyAlertPendingAction.actionType,
        document.getElementById("dailyAlertActionNote").value.trim()
      );
      closeDailyAlertActionDialog();
      await loadDailyAlerts(false);
      showDataStatus(
        "dailyAlertsStatus",
        l1T("dailyPerformance.alerts.actionSuccess"),
        "success"
      );
    } catch (error) {
      showDataStatus(
        "dailyAlertsStatus",
        error instanceof Error ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message) : l1T("dailyPerformance.alerts.actionError"),
        "error"
      );
    } finally {
      submitButton.disabled = false;
    }
  }
);

document.getElementById("dailyChecklist")?.addEventListener("change", event => {
  const taskKey = event.target.dataset.dailyTaskCheckbox;
  if (!taskKey) return;
  updateDailyTask(taskKey, event.target.checked);
});
function closeDailyTargetsDialog() {
  document.getElementById("dailyTargetsDialog").close();
}

function closeDailyManagerNoteDialog() {
  document.getElementById("dailyManagerNoteDialog").close();
}

document.getElementById("editDailyTargetsBtn")?.addEventListener("click", () => {
  document.getElementById("dailyTargetCustomersInput").value =
    dailyOperationTargets?.customersTarget ?? 0;
  document.getElementById("dailyTargetFollowupsInput").value =
    dailyOperationTargets?.followupsTarget ?? 0;
  document.getElementById("dailyTargetQuotationsInput").value =
    dailyOperationTargets?.quotationsTarget ?? 0;
  document.getElementById("dailyTargetsDialog").showModal();
});

document.getElementById("editDailyManagerNoteBtn")?.addEventListener("click", () => {
  document.getElementById("dailyManagerNoteTitleInput").value =
    dailyManagerNote?.title || "";
  document.getElementById("dailyManagerNoteTextInput").value = dailyManagerNote?.noteText || "";
  document.getElementById("dailyManagerNoteAudienceScope").value = dailyManagerNote?.audienceScope || "all";
  renderManagerNoteRecipients();
  syncManagerNoteRecipientsVisibility();
  document.getElementById("dailyManagerNoteDialog").showModal();
});


function escapeAttribute(value) { return escapeHtml(String(value || "")); }

function renderManagerNoteRecipients() {
  const container = document.getElementById("dailyManagerNoteRecipients");
  if (!container) return;
  const selected = new Set(dailyManagerNote?.recipientUserIds || []);
  container.innerHTML = employeeReportSettings.length
    ? employeeReportSettings.map(item => `<label class="daily-note-recipient"><input type="checkbox" value="${escapeAttribute(item.userId)}" ${selected.has(item.userId) ? "checked" : ""}><span>${escapeHtml(item.fullName)}</span></label>`).join("")
    : `<div class="empty-state">${escapeHtml(l1T('dailyPerformance.employeeTargets.noEmployees'))}</div>`;
}

function syncManagerNoteRecipientsVisibility() {
  const scope = document.getElementById("dailyManagerNoteAudienceScope")?.value || "all";
  document.getElementById("dailyManagerNoteRecipientsWrap")?.classList.toggle("hidden", scope !== "selected");
}


function renderEmployeeTargetsRows() {
  const body = document.getElementById("employeeTargetsBody");
  if (!body) return;
  body.innerHTML = employeeTargetsDialogRows.length ? employeeTargetsDialogRows.map((item, index) => `
    <tr data-employee-target-row="${index}">
      <td><strong>${escapeHtml(item.fullName)}</strong><br><small>${escapeHtml(item.role || "")}</small></td>
      <td><input type="checkbox" data-field="includeInDashboardPerformance" ${item.includeInDashboardPerformance ? "checked" : ""}></td>
      <td><input type="checkbox" data-field="includeInDailyReports" ${item.includeInDailyReports ? "checked" : ""}></td>
      <td><input type="checkbox" data-field="includeInTimelineReport" ${item.includeInTimelineReport ? "checked" : ""}></td>
      <td><input type="checkbox" data-field="requiresDailyTasks" ${item.requiresDailyTasks ? "checked" : ""}></td>
      <td><input type="checkbox" data-field="requiresTargets" ${item.requiresTargets ? "checked" : ""}></td>
      <td><input type="number" min="0" max="9999" data-field="customersTarget" value="${Number(item.customersTarget || 0)}" ${item.requiresTargets ? "" : "disabled"}></td>
      <td><input type="number" min="0" max="9999" data-field="followupsTarget" value="${Number(item.followupsTarget || 0)}" ${item.requiresTargets ? "" : "disabled"}></td>
      <td><input type="number" min="0" max="9999" data-field="quotationsTarget" value="${Number(item.quotationsTarget || 0)}" ${item.requiresTargets ? "" : "disabled"}></td>
    </tr>`).join("") : `<tr><td colspan="9">${escapeHtml(l1T('dailyPerformance.employeeTargets.noAccounts'))}</td></tr>`;
}

async function loadEmployeeTargetsDialog() {
  const date = document.getElementById("employeeTargetsEffectiveFrom")?.value || window.EmployeeReportSettingsService?.isoDate?.();
  showDataStatus("employeeTargetsStatus", l1T("dailyPerformance.employeeTargets.loadingSettings"), "info");
  try {
    employeeTargetsDialogRows = await window.EmployeeReportSettingsService.listForDate(date, { force: true });
    renderEmployeeTargetsRows();
    showDataStatus("employeeTargetsStatus", "");
  } catch (error) {
    showDataStatus("employeeTargetsStatus", window.PetatoeLocalization?.translateMessage?.(error.message) || error.message || l1T("dailyPerformance.employeeTargets.loadError"), "error");
  }
}

function openEmployeeTargetsDialog() {
  const input = document.getElementById("employeeTargetsEffectiveFrom");
  if (input && !input.value) input.value = window.EmployeeReportSettingsService?.isoDate?.() || new Date().toISOString().slice(0,10);
  document.getElementById("employeeTargetsDialog")?.showModal();
  loadEmployeeTargetsDialog();
}
function closeEmployeeTargetsDialog() { document.getElementById("employeeTargetsDialog")?.close(); }

document.getElementById("manageEmployeeTargetsBtn")?.addEventListener("click", openEmployeeTargetsDialog);
document.getElementById("dashboardRepresentativeVisibilityBtn")?.addEventListener("click", openEmployeeTargetsDialog);
document.getElementById("reloadEmployeeTargetsBtn")?.addEventListener("click", loadEmployeeTargetsDialog);
["closeEmployeeTargetsDialogBtn","cancelEmployeeTargetsBtn"].forEach(id => document.getElementById(id)?.addEventListener("click", closeEmployeeTargetsDialog));
document.getElementById("employeeTargetsBody")?.addEventListener("change", event => {
  const row = event.target.closest("tr[data-employee-target-row]");
  if (!row) return;
  const index = Number(row.dataset.employeeTargetRow);
  const item = employeeTargetsDialogRows[index];
  const field = event.target.dataset.field;
  if (!item || !field) return;
  item[field] = event.target.type === "checkbox" ? event.target.checked : Number(event.target.value || 0);
  if (field === "requiresTargets") renderEmployeeTargetsRows();
});
document.getElementById("employeeTargetsForm")?.addEventListener("submit", async event => {
  event.preventDefault();
  const effectiveFrom = document.getElementById("employeeTargetsEffectiveFrom").value;
  showDataStatus("employeeTargetsStatus", l1T("dailyPerformance.employeeTargets.saving"), "info");
  try {
    await window.EmployeeReportSettingsService.saveMany(employeeTargetsDialogRows.map(item => ({ ...item, effectiveFrom })));
    employeeReportSettings = await window.EmployeeReportSettingsService.listForDate();
    refreshDashboardRepresentativeOptions();
    closeEmployeeTargetsDialog();
    renderDailyOperations();
    if (activeViewKey === "dashboard") renderDashboard();
    dailyPerformanceSnapshot = null;
    showDataStatus("dailyOperationsStatus", l1T("dailyPerformance.employeeTargets.saved"), "success");
  } catch (error) {
    showDataStatus("employeeTargetsStatus", window.PetatoeLocalization?.translateMessage?.(error.message) || error.message || l1T("dailyPerformance.employeeTargets.saveError"), "error");
  }
});

["closeDailyTargetsDialogBtn","cancelDailyTargetsBtn"].forEach(id => {
  document.getElementById(id)?.addEventListener("click", closeDailyTargetsDialog);
});
["closeDailyManagerNoteDialogBtn","cancelDailyManagerNoteBtn"].forEach(id => {
  document.getElementById(id)?.addEventListener("click", closeDailyManagerNoteDialog);
});

document.getElementById("dailyTargetsForm")?.addEventListener("submit", async event => {
  event.preventDefault();
  try {
    dailyOperationTargets = await window.DailyOperationsService.saveTargets({
      customersTarget: document.getElementById("dailyTargetCustomersInput").value,
      followupsTarget: document.getElementById("dailyTargetFollowupsInput").value,
      quotationsTarget: document.getElementById("dailyTargetQuotationsInput").value
    });
    closeDailyTargetsDialog();
    renderDailyOperations();
    showDataStatus("dailyOperationsStatus", l1T("dailyOperations.targets.saved"), "success");
  } catch (error) {
    showDataStatus("dailyOperationsStatus", error instanceof Error ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message) : l1T("dailyOperations.targets.saveError"), "error");
  }
});


document.getElementById("dailyOperationsView")?.addEventListener("click", event => {
  const view = event.target.closest("[data-daily-open-view]")?.dataset.dailyOpenView;
  if (view) switchView(view);
});

document.getElementById("addUserBtn")?.addEventListener("click", () => openUserDialog());
document.getElementById("closeUserDialogBtn")?.addEventListener("click", closeUserDialog);
document.getElementById("cancelUserDialogBtn")?.addEventListener("click", closeUserDialog);
document.getElementById("userForm")?.addEventListener("submit", saveUserForm);
document.getElementById("userRole")?.addEventListener("change", syncInstallationTechnicianBindingFields);
document.getElementById("userDataAccessMode")?.addEventListener("change", syncUserDataAccessFields);
document.getElementById("userAllowedRepresentativesSearch")?.addEventListener("input", filterAllowedRepresentativesList);
document.getElementById("userAllowedRepresentativesList")?.addEventListener("change", event => {
  if (event.target.matches('input[type="checkbox"]')) updateAllowedRepresentativesCount();
});
document.getElementById("selectAllAllowedRepresentativesBtn")?.addEventListener("click", () => setAllowedRepresentativesSelection("all"));
document.getElementById("clearAllowedRepresentativesBtn")?.addEventListener("click", () => setAllowedRepresentativesSelection("none"));
document.getElementById("selectOwnRepresentativeBtn")?.addEventListener("click", () => setAllowedRepresentativesSelection("own"));
document.getElementById("userRepresentative")?.addEventListener("change", () => {
  if ((document.getElementById("userDataAccessMode")?.value || "") === "selected") updateAllowedRepresentativesCount();
});
document.getElementById("userInstallationAccessMode")?.addEventListener("change", syncUserInstallationAccessFields);
document.getElementById("userInstallationRepresentativesSearch")?.addEventListener("input", filterInstallationRepresentativesList);
document.getElementById("userInstallationRepresentativesList")?.addEventListener("change", event => {
  if (event.target.matches('input[type="checkbox"]')) updateInstallationRepresentativesCount();
});
document.getElementById("selectAllInstallationRepresentativesBtn")?.addEventListener("click", () => setInstallationRepresentativesSelection("all"));
document.getElementById("clearInstallationRepresentativesBtn")?.addEventListener("click", () => setInstallationRepresentativesSelection("none"));
document.getElementById("selectOwnInstallationRepresentativeBtn")?.addEventListener("click", () => setInstallationRepresentativesSelection("own"));
document.getElementById("userRepresentative")?.addEventListener("change", () => {
  if ((document.getElementById("userInstallationAccessMode")?.value || "") === "selected") updateInstallationRepresentativesCount();
});

document.getElementById("usersTableBody")?.addEventListener("click", event => {
  const editId = event.target.dataset.editUser;
  const resetId = event.target.dataset.resetPassword;
  if (editId) {
    const user = userRecords.find(item => item.id === editId);
    if (user) openUserDialog(user);
  }
  if (resetId) resetUserPassword(resetId);
});

["usersSearch","usersRoleFilter","usersStatusFilter"].forEach(id => {
  document.getElementById(id)?.addEventListener("input", renderUsers);
  document.getElementById(id)?.addEventListener("change", renderUsers);
});

document.getElementById("permissionsRoleSelect")?.addEventListener("change", event => {
  loadRolePermissions(event.target.value).catch(error => showDataStatus("permissionsStatus", error.message, "error"));
});
document.getElementById("savePermissionsBtn")?.addEventListener("click", savePermissions);
document.getElementById("refreshActivityBtn")?.addEventListener("click", () => loadActivity(true));
["activitySearch","activityActionFilter"].forEach(id => {
  document.getElementById(id)?.addEventListener("input", renderActivity);
  document.getElementById(id)?.addEventListener("change", renderActivity);
});


document.getElementById("createBackupBtn")?.addEventListener("click", exportBackup);
document.getElementById("downloadBackupBtn")?.addEventListener("click", exportBackup);
document.getElementById("backupFileInput")?.addEventListener("change", event => {
  inspectBackupFile(event.target.files?.[0] || null);
});
document.getElementById("restoreBackupBtn")?.addEventListener("click", restoreSelectedBackup);
document.getElementById("refreshBackupHistoryBtn")?.addEventListener("click", () => loadBackupHistory(true));
document.getElementById("saveSystemSettingsBtn")?.addEventListener("click", saveSystemSettings);
document.getElementById("systemSettingsForm")?.addEventListener("submit", saveSystemSettings);

document.getElementById("refreshSystemHealthBtn")?.addEventListener("click", () => loadSystemHealth(true, { refreshRetention: true }));
document.getElementById("refreshReportsBtn")?.addEventListener("click", async () => {
  await Promise.all([
    loadCustomersFromSupabase(true),
    loadFollowupsFromSupabase(true),
    loadQuotationsFromSupabase(true)
  ]);
  populateReportsRepresentativeFilter();
  renderReportsOverview();
});
document.getElementById("openExportCenterBtn")?.addEventListener("click", openReportsExportCenter);
document.getElementById("closeReportsExportDialogBtn")?.addEventListener("click", closeReportsExportCenter);
document.getElementById("closeReportsExportDialogFooterBtn")?.addEventListener("click", closeReportsExportCenter);
document.getElementById("exportReportsExcelBtn")?.addEventListener("click", exportReportsExcel);
document.getElementById("exportReportsPdfBtn")?.addEventListener("click", exportReportsPdf);
document.getElementById("exportReportsPngBtn")?.addEventListener("click", exportReportsPng);
document.getElementById("exportReportsCsvBtn")?.addEventListener("click", exportReportsCsv);
document.getElementById("resetReportsFiltersBtn")?.addEventListener("click", resetReportsFilters);
["reportsDateFrom","reportsDateTo","reportsRepresentativeFilter"].forEach(id => {
  document.getElementById(id)?.addEventListener("change", renderReportsOverview);
});
document.getElementById("reportsSalesTarget")?.addEventListener("change", () => {
  saveReportsTarget();
  renderReportsOverview();
});
document.querySelectorAll("[data-customer-analytics]").forEach(button => {
  button.addEventListener("click", () => {
    activeCustomerAnalyticsTab = button.dataset.customerAnalytics;
    document.querySelectorAll("[data-customer-analytics]").forEach(item => {
      item.classList.toggle("active", item === button);
    });
    if (currentReportsSnapshot) renderCustomerAnalytics(currentReportsSnapshot);
  });
});


document.getElementById("runDiagnosticsBtn")?.addEventListener("click", runEnterpriseDiagnostics);
document.getElementById("downloadDiagnosticsJsonBtn")?.addEventListener("click", () => {
  if (!latestDiagnosticsReport) return;
  const stamp = new Date().toISOString().replaceAll(":", "-");
  downloadTextFile(
    `kyum-diagnostics-${stamp}.json`,
    JSON.stringify(latestDiagnosticsReport, null, 2),
    "application/json;charset=utf-8"
  );
});
document.getElementById("downloadDiagnosticsHtmlBtn")?.addEventListener("click", () => {
  if (!latestDiagnosticsReport) return;
  const stamp = new Date().toISOString().replaceAll(":", "-");
  downloadTextFile(
    `kyum-diagnostics-${stamp}.html`,
    diagnosticsHtml(latestDiagnosticsReport),
    "text/html;charset=utf-8"
  );
});

document.getElementById("resetPerformanceMetricsBtn")?.addEventListener("click", () => {
  window.PerformanceMonitor?.reset?.();
  window.HealthAlertsEngine?.resetHistory?.();
  renderPerformanceMonitor();
  if (systemHealthSnapshot) renderSystemHealth();
});


(function setupQuotationCustomerSearchableSelect() {
  const wrapper = document.getElementById("quotationCustomerCombobox");
  const input = document.getElementById("quotationCustomerSearch");
  const toggle = document.getElementById("quotationCustomerToggle");
  const options = document.getElementById("quotationCustomerOptions");
  const select = document.getElementById("quotationCustomer");
  const dialog = document.getElementById("quotationDialog");
  if (!wrapper || !input || !toggle || !options || !select) return;

  input.addEventListener("focus", openQuotationCustomerOptions);
  input.addEventListener("click", openQuotationCustomerOptions);
  toggle.addEventListener("click", () => {
    if (wrapper.dataset.open === "true") {
      closeQuotationCustomerOptions();
      return;
    }
    input.focus();
    openQuotationCustomerOptions();
  });

  input.addEventListener("input", () => {
    const selectedId = input.dataset.selectedCustomerId || "";
    const selected = customers.find(item => String(item.id) === String(selectedId)) || null;
    if (!selected || input.value !== quotationCustomerDisplay(selected)) {
      select.value = "";
      input.dataset.selectedCustomerId = "";
      input.setCustomValidity(customerT("crmService.customers.search.selectValid","اختر قيمة صحيحة من القائمة."));
    }
    openQuotationCustomerOptions();
  });

  input.addEventListener("keydown", event => {
    if (event.key === "Escape") {
      closeQuotationCustomerOptions();
      return;
    }
    if (event.key === "ArrowDown") {
      event.preventDefault();
      openQuotationCustomerOptions();
      options.querySelector(".searchable-select-option")?.focus();
    }
  });

  options.addEventListener("click", event => {
    const button = event.target.closest("[data-quotation-customer-id]");
    if (!button) return;
    setQuotationCustomerSelection(button.dataset.quotationCustomerId);
    input.focus();
  });

  options.addEventListener("keydown", event => {
    const current = event.target.closest(".searchable-select-option");
    if (!current) return;
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      const buttons = [...options.querySelectorAll(".searchable-select-option")];
      const index = buttons.indexOf(current);
      const nextIndex = event.key === "ArrowDown"
        ? Math.min(buttons.length - 1, index + 1)
        : Math.max(0, index - 1);
      buttons[nextIndex]?.focus();
    } else if (event.key === "Escape") {
      closeQuotationCustomerOptions();
      input.focus();
    }
  });

  select.addEventListener("change", syncQuotationCustomerSearchFromSelect);

  document.addEventListener("pointerdown", event => {
    if (!wrapper.contains(event.target)) closeQuotationCustomerOptions();
  });

  dialog?.addEventListener("close", closeQuotationCustomerOptions);
})();


(function setupOperationalCustomerRepresentativeSync() {
  const followupCustomer = document.getElementById("followupCustomer");
  const followupRepresentative = document.getElementById("followupRepresentative");
  followupCustomer?.addEventListener("change", () => {
    const customer = customerById(followupCustomer.value);
    const representativeId = operationalDefaultRepresentativeId(customer?.representativeId);
    if (followupRepresentative && representativeId) followupRepresentative.value = representativeId;
  });
})();

setOptions();
(() => {
  const date = document.getElementById("dailyPerformanceDate");
  if (date) {
    date.value = window.DailyPerformanceService?.localDate?.()
      || dailyLocalDate();
  }
})();
(() => {
  const now = new Date();
  const first = new Date(now.getFullYear(), now.getMonth(), 1);
  const from = document.getElementById("reportsDateFrom");
  const to = document.getElementById("reportsDateTo");
  if (from) from.value = first.toISOString().slice(0, 10);
  if (to) to.value = now.toISOString().slice(0, 10);
  const target = document.getElementById("reportsSalesTarget");
  if (target) {
    target.value = localStorage.getItem("kyum_reports_sales_target") || "100000";
  }
})();


// Phase M10.6 — Daily suggested customer contact report.
document.getElementById("dailyOperationsView")?.addEventListener("click", async event => {
  if (event.target.closest("#dailyWhatsAppTemplateImageBtn")) {
    document.getElementById("dailyWhatsAppTemplateImage")?.click();
    return;
  }
  if (event.target.closest("#dailyWhatsAppTemplateRemoveImageBtn")) {
    dailyWhatsAppTemplatePendingFile = null;
    dailyWhatsAppTemplateRemoveImage = true;
    renderDailyWhatsAppTemplate();
    updateDailyWhatsAppTemplateStatus(l1T("dailyOperations.whatsapp.imageRemovePending"));
    return;
  }
  if (event.target.closest("#dailyWhatsAppTemplateSaveBtn")) {
    await saveDailyWhatsAppTemplate();
    return;
  }
  const shareButton = event.target.closest("[data-daily-whatsapp-share]");
  if (shareButton) {
    shareButton.disabled = true;
    try {
      await window.WhatsAppTemplateService?.shareImageAndMessage?.(
        dailyWhatsAppTemplate,
        shareButton.dataset.dailyWhatsappShare
      );
    } catch (error) {
      if (error?.name !== "AbortError") {
        console.error("WhatsApp share failed", error);
        updateDailyWhatsAppTemplateStatus(l1T("dailyOperations.whatsapp.shareImageError"), "error");
      }
    } finally {
      shareButton.disabled = false;
    }
    return;
  }

  const teamRetryButton = event.target.closest("[data-daily-team-retry]");
  if (teamRetryButton) {
    loadDailySuggestedTeam(true);
    return;
  }

  const retryButton = event.target.closest("[data-daily-suggested-retry]");
  if (retryButton) {
    loadDailySuggestedCustomers(true);
    return;
  }

  if (event.target.closest("[data-daily-suggested-add-customer]")) {
    document.getElementById("addCustomerBtn")?.click();
    return;
  }

  if (event.target.closest("[data-daily-suggested-import]")) {
    document.getElementById("importCustomersBtn")?.click();
    return;
  }

  const followupCustomerId = event.target.closest("[data-daily-suggested-followup]")?.dataset.dailySuggestedFollowup;
  if (followupCustomerId) {
    pendingDailySuggestionCompletion = null;
    openFollowupDialog(followupCustomerId);
    return;
  }

  const contactedButton = event.target.closest("[data-daily-suggested-contacted]");
  const contactedCustomerId = contactedButton?.dataset.dailySuggestedContacted;
  if (contactedCustomerId) {
    pendingDailySuggestionCompletion = {
      customerId: contactedCustomerId,
      suggestionId: contactedButton.dataset.dailySuggestionId || null
    };
    openFollowupDialog(contactedCustomerId);
    const completed = document.getElementById("followupCompleted");
    const result = document.getElementById("followupResult");
    if (completed) completed.value = "true";
    if (result) result.value = "تم التواصل";
  }
});

document.getElementById("dailyWhatsAppTemplateMessage")?.addEventListener("input", event => {
  const count = document.getElementById("dailyWhatsAppTemplateCount");
  if (count) count.textContent = String(event.target.value.length);
});

document.getElementById("dailyWhatsAppTemplateImage")?.addEventListener("change", event => {
  const file = event.target.files?.[0] || null;
  if (!file) return;
  if (!(["image/jpeg", "image/png", "image/webp"].includes(file.type))) {
    updateDailyWhatsAppTemplateStatus(l1T("dailyOperations.whatsapp.invalidImage"), "error");
    event.target.value = "";
    return;
  }
  if (file.size > 5 * 1024 * 1024) {
    updateDailyWhatsAppTemplateStatus(l1T("dailyOperations.whatsapp.imageTooLarge"), "error");
    event.target.value = "";
    return;
  }
  dailyWhatsAppTemplatePendingFile = file;
  dailyWhatsAppTemplateRemoveImage = false;
  updateDailyWhatsAppTemplateStatus(l1T("dailyOperations.whatsapp.newImageReady"));
  renderDailyWhatsAppTemplate();
});

// Phase M9.2 — Daily Operations phone ownership lookup.
(function setupDailyPhoneLookup() {
  const form = document.getElementById("dailyPhoneLookupForm");
  const input = document.getElementById("dailyPhoneLookupInput");
  const result = document.getElementById("dailyPhoneLookupResult");
  const button = document.getElementById("dailyPhoneLookupButton");
  if (!form || !input || !result || !button) return;

  let lookupRequestSequence = 0;

  function resetLookupResult() {
    result.className = "daily-phone-lookup-result hidden";
    result.textContent = "";
  }

  function showLookupResult(type, html) {
    result.className = `daily-phone-lookup-result is-${type}`;
    result.innerHTML = html;
  }

  input.addEventListener("input", () => {
    // Invalidate any in-flight lookup and immediately clear the previous result
    // whenever the user edits or removes the searched phone number.
    lookupRequestSequence += 1;
    resetLookupResult();
  });

  async function openExistingCustomer(customerId) {
    if (!customerId) return;
    if (!customersLoaded) await loadCustomersFromSupabase(true);
    const customer = customers.find(item => String(item.id) === String(customerId));
    if (!customer) return;
    switchView("customers");
    window.setTimeout(() => showCustomerDetails(customer.id), 0);
  }

  form.addEventListener("submit", async event => {
    event.preventDefault();
    const normalizedPhone = normalizePhone(input.value);
    const requestSequence = ++lookupRequestSequence;
    resetLookupResult();

    if (!isValidSaudiMobile(normalizedPhone)) {
      showLookupResult("error", escapeHtml(l1T("dailyOperations.phoneLookup.invalid")));
      input.focus();
      return;
    }

    button.disabled = true;
    button.textContent = l1T("dailyOperations.phoneLookup.searching");
    try {
      const customer = await findCustomerByPhone(normalizedPhone);
      if (
        requestSequence !== lookupRequestSequence
        || normalizePhone(input.value) !== normalizedPhone
      ) return;
      if (!customer) {
        showLookupResult("success", l1T("dailyOperations.phoneLookup.notLinked",{phone:`<strong>${escapeHtml(normalizedPhone)}</strong>`}));
        return;
      }

      const details = customerPhoneOwnershipDetails(customer);
      const repLine = details.representativeName
        ? l1T("dailyOperations.phoneLookup.assignedRep",{name:`<strong>«${escapeHtml(details.representativeName)}»</strong>`})
        : l1T("dailyOperations.phoneLookup.noRep");
      const companyLine = details.canAccess && details.type === "شركة" && details.contactPersonName
        ? `<br>${l1T("dailyOperations.phoneLookup.contactPerson",{name:`<strong>«${escapeHtml(details.contactPersonName)}»</strong>`})}`
        : "";
      const scopeLine = details.canAccess
        ? ""
        : `<br><strong>${escapeHtml(l1T("dailyOperations.phoneLookup.outOfScope"))}</strong>`;
      showLookupResult(
        "warning",
        `${l1T("dailyOperations.phoneLookup.linkedWarning",{phone:`<strong>${escapeHtml(normalizedPhone)}</strong>`,name:`<strong>«${escapeHtml(details.name)}»</strong>`})}<br>${repLine}${companyLine}${scopeLine}`
        + (details.canAccess && details.id ? `<div class="daily-phone-result-actions"><button type="button" class="secondary-btn compact-btn" data-open-existing-customer="${escapeHtml(String(details.id))}">${escapeHtml(l1T("dailyOperations.phoneLookup.openCustomer"))}</button></div>` : "")
      );
    } catch (error) {
      if (
        requestSequence === lookupRequestSequence
        && normalizePhone(input.value) === normalizedPhone
      ) {
        showLookupResult("error", escapeHtml(error instanceof Error ? (window.PetatoeLocalization?.translateMessage?.(error.message) || error.message) : l1T("dailyOperations.phoneLookup.error")));
      }
    } finally {
      button.disabled = false;
      button.textContent = l1T("dailyOperations.phoneLookup.search");
    }
  });

  result.addEventListener("click", event => {
    const customerId = event.target.closest("[data-open-existing-customer]")?.dataset.openExistingCustomer;
    if (customerId) openExistingCustomer(customerId);
  });
})();

window.addEventListener("petatoe-language-changed", () => {
  window.PetatoeLocalization?.applyStatic?.(document);
  refreshDashboardRepresentativeOptions();
  syncDashboardDatePlaceholderState();
  if (activeViewKey === "dashboard") renderDashboard();
  if (customersLoaded) {
    renderCustomers();
    if (activeViewKey === "customers") showDataStatus("customersStatus", formatOfflineCacheStatus(window.CustomersService?.getLastReadStatus?.()), "info");
  }
  if (followupsLoaded) renderFollowups();
  if (quotationsLoaded) {
    renderQuotations();
    if (activeViewKey === "quotations") showDataStatus("quotationsStatus", formatOfflineCacheStatus(window.QuotationsService?.getLastReadStatus?.()), "info");
  }
  if (activeViewKey === "dailyOperations") {
    renderDailyOperations();
    renderDailyWhatsAppTemplate();
    renderDailyChecklist(dailyLocalDate(), window.CustomerAuth?.getState?.().profile);
  }
  if (dailyPerformanceSnapshot) {
    renderDailyPerformanceReport();
    renderDailyPerformanceDetail();
    renderDailyAttendance();
    renderDailyActivityTimeline();
    renderDailyAlerts();
    renderDailyAlertsReport();
  }
  if (activeViewKey === "reportsOverview" && currentReportsSnapshot) renderReportsOverview();
});
