import 'dart:convert';

class EmployeePhotoAsset {
  const EmployeePhotoAsset({
    required this.url,
    required this.publicId,
    required this.folder,
  });

  final String url;
  final String publicId;
  final String folder;
}

class EducationItem {
  const EducationItem({
    required this.id,
    required this.degreeName,
    required this.instituteName,
    required this.result,
    required this.passingYear,
    this.certificateName = '',
  });

  final String id;
  final String degreeName;
  final String instituteName;
  final String result;
  final String passingYear;
  final String certificateName;

  Map<String, dynamic> toMap() => {
    'id': id,
    'degree_name': degreeName,
    'institute_name': instituteName,
    'result': result,
    'passing_year': passingYear,
    'certificate_name': certificateName,
  };

  factory EducationItem.fromMap(Map<String, dynamic> map) => EducationItem(
    id: map['id'] as String? ?? '',
    degreeName: map['degree_name'] as String? ?? '',
    instituteName: map['institute_name'] as String? ?? '',
    result: map['result'] as String? ?? '',
    passingYear: map['passing_year'] as String? ?? '',
    certificateName: map['certificate_name'] as String? ?? '',
  );
}

class ExperienceItem {
  const ExperienceItem({
    required this.id,
    required this.companyName,
    required this.position,
    required this.address,
    required this.workingDuration,
  });

  final String id;
  final String companyName;
  final String position;
  final String address;
  final String workingDuration;

  Map<String, dynamic> toMap() => {
    'id': id,
    'company_name': companyName,
    'position': position,
    'address': address,
    'working_duration': workingDuration,
  };

  factory ExperienceItem.fromMap(Map<String, dynamic> map) => ExperienceItem(
    id: map['id'] as String? ?? '',
    companyName: map['company_name'] as String? ?? '',
    position: map['position'] as String? ?? '',
    address: map['address'] as String? ?? '',
    workingDuration: map['working_duration'] as String? ?? '',
  );
}

class DocumentItem {
  const DocumentItem({
    required this.id,
    required this.documentType,
    required this.documentNumber,
    required this.fileName,
    required this.uploadedDate,
  });

  final String id;
  final String documentType;
  final String documentNumber;
  final String fileName;
  final String uploadedDate;

  Map<String, dynamic> toMap() => {
    'id': id,
    'document_type': documentType,
    'document_number': documentNumber,
    'file_name': fileName,
    'uploaded_date': uploadedDate,
  };

  factory DocumentItem.fromMap(Map<String, dynamic> map) => DocumentItem(
    id: map['id'] as String? ?? '',
    documentType: map['document_type'] as String? ?? '',
    documentNumber: map['document_number'] as String? ?? '',
    fileName: map['file_name'] as String? ?? '',
    uploadedDate: map['uploaded_date'] as String? ?? '',
  );
}

class Employee {
  const Employee({
    required this.id,
    required this.employeeId,
    this.employeeUid = '',
    this.employeeUuid = '',
    this.employeeCode = '',
    required this.firstName,
    required this.lastName,
    required this.emailAddress,
    required this.phoneNumber,
    required this.gender,
    required this.dob,
    this.organizationId = '',
    required this.organizationName,
    required this.department,
    required this.designation,
    required this.employmentType,
    required this.joiningDate,
    required this.status,
    this.bloodGroup = '',
    this.userType = 'EMPLOYEE',
    this.contractEndDate = '',
    this.profileImageUrl = '',
    this.profileImagePublicId = '',
    this.profileImageFolder = '',
    this.street = '',
    this.city = '',
    this.state = '',
    this.postalCode = '',
    this.country = 'India',
    this.permanentAddress = '',
    this.permanentState = '',
    this.permanentCity = '',
    this.permanentDistrict = '',
    this.permanentPincode = '',
    this.permanentCountry = 'India',
    this.sameAsPermanent = false,
    this.presentAddress = '',
    this.presentState = '',
    this.presentCity = '',
    this.presentDistrict = '',
    this.presentPincode = '',
    this.presentCountry = 'India',
    this.educationDegree = '',
    this.educationInstitution = '',
    this.educationYear = '',
    this.educationGrade = '',
    this.educationListJson = '',
    this.educationType = 'Employee',
    this.experienceCompany = '',
    this.experienceRole = '',
    this.experienceYears = '',
    this.experienceListJson = '',
    this.originalDob = '',
    this.personalMobile = '',
    this.passportNumber = '',
    this.drivingLicenseNumber = '',
    this.drivingLicenseBatch = '',
    this.healthIssues = '',
    this.emergencyName = '',
    this.emergencyMobile = '',
    this.referredByName = '',
    this.referredByMobile = '',
    this.fatherName = '',
    this.motherName = '',
    this.maritalStatus = 'Unmarried',
    this.spouseName = '',
    this.kids1Name = '',
    this.kids2Name = '',
    this.kids3Name = '',
    this.bankAccountHolder = '',
    this.bankName = '',
    this.bankAccountNumber = '',
    this.bankIfsc = '',
    this.bankBranch = '',
    this.bankAccountType = 'Savings',
    this.panNumber = '',
    this.aadhaarNumber = '',
    this.eduCertificatesUrl = '',
    this.bloodGroupReport = '',
    this.documentListJson = '',
    this.facebookUrl = '',
    this.twitterUrl = '',
    this.linkedinUrl = '',
    this.googleUrl = '',
    this.personalHistoryDetails = '',
    this.hasCriminalCases = false,
    this.criminalCaseDetails = '',
    this.salaryType = 'Monthly',
    this.salaryBasic = 0.0,
    this.salaryHra = 0.0,
    this.salaryEducationAllowance = 0.0,
    this.salarySpecialAllowance = 0.0,
    this.salaryTravelAllowance = 0.0,
    this.salaryOtherAllowance = 0.0,
    this.salaryAllowances = 0.0,
    this.salaryTax = 0.0,
    this.salaryPf = 0.0,
    this.salaryEsi = 0.0,
    this.salaryEsiEmployer = 0.0,
    this.salaryProfessionalTax = 0.0,
    this.salaryTotalCtc = 0.0,
    this.insurancePolicyNo = '',
    this.insuranceProvider = '',
    this.insuranceCoverage = 0.0,
    this.pfNumber = '',
    this.pfUan = '',
    this.esiNumber = '',
    this.leaveDetails = '',
    this.inTime = '',
    this.outTime = '',
    this.leaveType = 'As Needed',
    this.leaveAllocationFrequency = 'Monthly',
    this.allowedLeaves = 1.0,
    this.monthlyLeaveAllowance = 3.0,
    this.monthlyPermissionLimitHours = 3.0,
    this.dailyPermissionLimitHours = 1.0,
    this.effectiveDate = '',
    this.requiresLeaveApproval = true,
    this.companyAssets = '',
    this.reportingManager = '',
    this.reportingManagerId = '',
    this.businessUnit = '',
    this.workLocation = '',
    this.workScheduleType = 'Fixed Schedule',
    this.reportingManagerTitle = 'Managing Director',
    this.adminName = '',
    this.coordinatorName = '',
    this.coordinatorPhone = '',
    this.weeklyOffDay = '',
    this.teamName = '',
    this.disciplinaryRecords = '',
    this.temporaryPassword = '',
    this.passwordHash = '',
    this.encryptedPassword = '',
    this.accessPermissions = const [],
    this.requiredWorkingHours = 9.0,
    this.isStaticEmployee = false,
    this.isDynamicEmployee = false,
    this.siteLatitude = 0.0,
    this.siteLongitude = 0.0,
    this.siteAllowedRadiusMeters = 15,
    this.siteRequireGpsVerification = true,
  });

  /// Check if the user is a Super Admin.
  /// Super Admin has unconditional full access to all modules and actions.
  bool get isSuperAdmin {
    final type = userType.trim().toUpperCase();
    return type == 'SUPER_ADMIN' || type == 'SUPER ADMIN';
  }

  /// Indicates whether this employee is required to track daily attendance.
  bool get isAttendanceTracked {
    return true;
  }

  /// Check if the user has access to a specific permission.
  /// Super Admin always returns true.
  /// Other users are checked against their explicit accessPermissions list.
  bool hasPermission(String permission) {
    if (isSuperAdmin) return true;
    final normalized = permission.replaceAll('\n', ' ').trim().toLowerCase();
    final normClean = normalized.replaceAll(RegExp(r'[\s\-_&]+'), '');

    return accessPermissions.any((p) {
      final pLower = p.replaceAll('\n', ' ').trim().toLowerCase();
      if (pLower == normalized) return true;
      final pClean = pLower.replaceAll(RegExp(r'[\s\-_&]+'), '');
      if (pClean == normClean) return true;

      // On Duty aliases:
      // Regular user: 'My On Duty', 'On-Duty', 'On Duty', 'onduty'
      if ((normClean == 'myonduty' || normClean == 'onduty') &&
          (pClean == 'myonduty' || pClean == 'onduty'))
        return true;
      // Admin management: 'On-Duty Management', 'On Duty Management'
      if ((normClean == 'ondutymanagement' ||
              normClean == 'myondutymanagement') &&
          (pClean == 'ondutymanagement' || pClean == 'myondutymanagement'))
        return true;

      // Leave aliases
      if ((normClean == 'leave' ||
              normClean == 'leaves' ||
              normClean == 'leavemanagement') &&
          (pClean == 'leave' ||
              pClean == 'leaves' ||
              pClean == 'leavemanagement'))
        return true;

      // Permission aliases
      if ((normClean == 'permission' ||
              normClean == 'permissions' ||
              normClean == 'mypermission') &&
          (pClean == 'permission' ||
              pClean == 'permissions' ||
              pClean == 'mypermission'))
        return true;
      if ((normClean == 'permissionmanagement' ||
              normClean == 'permissionmgmt') &&
          (pClean == 'permissionmanagement' || pClean == 'permissionmgmt'))
        return true;

      // Tasks & Clocking aliases
      if ((normClean == 'tasksandclockingmanagement' ||
              normClean == 'tasksclockingmanagement' ||
              normClean == 'tasksandtimesheets') &&
          (pClean == 'tasksandclockingmanagement' ||
              pClean == 'tasksclockingmanagement' ||
              pClean == 'tasksandtimesheets'))
        return true;
      if ((normClean == 'mytasks' || normClean == 'tasks') &&
          (pClean == 'mytasks' || pClean == 'tasks'))
        return true;
      if ((normClean == 'timeclocking' || normClean == 'clocking') &&
          (pClean == 'timeclocking' || pClean == 'clocking'))
        return true;

      // Site visit aliases
      if ((normClean == 'sitevisitattendancemgmt' ||
              normClean == 'sitevisitattendancemanagement') &&
          (pClean == 'sitevisitattendancemanagement' ||
              pClean == 'sitevisitattendancemgmt'))
        return true;
      if (normClean == 'sitevisitattendance' && pClean == 'sitevisitattendance')
        return true;

      // Organization aliases
      if (normClean == 'organizationstructure' &&
          pClean == 'organizationstructure')
        return true;
      if (normClean == 'organizationmanagement' &&
          pClean == 'organizationmanagement')
        return true;
      if ((normClean == 'hierarchy' || normClean == 'employeehierarchy') &&
          (pClean == 'hierarchy' || pClean == 'employeehierarchy'))
        return true;

      // Incentive aliases
      if ((normClean == 'incentiverequest' || normClean == 'incentive') &&
          (pClean == 'incentive' || pClean == 'incentiverequest'))
        return true;
      if (normClean == 'incentivemanagement' && pClean == 'incentivemanagement')
        return true;

      // Payroll aliases
      if (normClean == 'mypayslips' && pClean == 'mypayslips') return true;
      if (normClean == 'payrollhistory' && pClean == 'payrollhistory')
        return true;
      if (normClean == 'payrollsettings' && pClean == 'payrollsettings')
        return true;
      if (normClean == 'payroll' && pClean == 'payroll') return true;

      // Project aliases
      if ((normClean == 'projects' || normClean == 'project' || normClean == 'projectoperations') &&
          (pClean == 'projects' || pClean == 'project' || pClean == 'projectoperations'))
        return true;

      // Fund Requester & Fund Management aliases
      if (normClean == 'fundrequester' ||
          normClean == 'fundrequest' ||
          normClean == 'fundmanagement') {
        if (pClean == 'fundrequester' ||
            pClean == 'fundrequest' ||
            pClean == 'fundmanagement' ||
            pClean == 'projects' ||
            pClean == 'project' ||
            pClean == 'projectoperations' ||
            pClean == 'admin') {
          return true;
        }
      }

      return false;
    });
  }

  /// Check if the user has access to the HRMS module (Super Admin or any HRMS permission)
  bool get canAccessHrms {
    if (isSuperAdmin) return true;
    if (accessPermissions.isEmpty) return false;
    return accessPermissions.any((p) {
      final pLower = p.replaceAll('\n', ' ').trim().toLowerCase();
      final pClean = pLower.replaceAll(RegExp(r'[\s\-_&]+'), '');
      return pClean == 'hrms' ||
          pClean == 'humanresource' ||
          pClean == 'organizationmanagement' ||
          pClean == 'organizationstructure' ||
          pClean == 'hierarchy' ||
          pClean == 'employeehierarchy' ||
          pClean == 'employeemanagement' ||
          pClean == 'responses' ||
          pClean == 'attendance' ||
          pClean == 'attendancemanagement' ||
          pClean == 'attendancesettings' ||
          pClean == 'onduty' ||
          pClean == 'myonduty' ||
          pClean == 'ondutymanagement' ||
          pClean == 'mytasks' ||
          pClean == 'timeclocking' ||
          pClean == 'tasksandclockingmanagement' ||
          pClean == 'tasksclockingmanagement' ||
          pClean == 'taskstimesheets' ||
          pClean == 'sitevisitattendance' ||
          pClean == 'sitevisitattendancemanagement' ||
          pClean == 'sitevisitattendancemgmt' ||
          pClean == 'leavemanagement' ||
          pClean == 'leave' ||
          pClean == 'leaves' ||
          pClean == 'permission' ||
          pClean == 'permissionmanagement' ||
          pClean == 'salarysettings' ||
          pClean == 'assetsettings' ||
          pClean == 'assetmanagement' ||
          pClean == 'myasset' ||
          pClean == 'loan' ||
          pClean == 'loanmanagement' ||
          pClean == 'fundrequester' ||
          pClean == 'fundrequest' ||
          pClean == 'myexit' ||
          pClean == 'exitmanagement' ||
          pClean == 'incentiverequest' ||
          pClean == 'incentivemanagement' ||
          pClean == 'incentive' ||
          pClean == 'mypayslips' ||
          pClean == 'payroll' ||
          pClean == 'payrollhistory' ||
          pClean == 'payrollsettings';
    });
  }

  /// Check if the user has access to the Inventory module
  bool get canAccessInventory {
    if (isSuperAdmin) return true;
    return accessPermissions.any((p) {
      final pLower = p.replaceAll('\n', ' ').trim().toLowerCase();
      return pLower == 'inventory' ||
          pLower == 'items' ||
          pLower == 'inventory adjustments' ||
          pLower == 'customers' ||
          pLower == 'quotes' ||
          pLower == 'sales orders' ||
          pLower == 'invoices' ||
          pLower == 'delivery challans' ||
          pLower == 'payments received' ||
          pLower == 'credit notes' ||
          pLower == 'e-way bills' ||
          pLower == 'vendors' ||
          pLower == 'expenses' ||
          pLower == 'purchase orders' ||
          pLower == 'bills';
    });
  }

  /// Check if the user has access to the Accounts module
  bool get canAccessAccounts {
    if (isSuperAdmin) return true;
    return accessPermissions.any((p) {
      final pLower = p.replaceAll('\n', ' ').trim().toLowerCase();
      return pLower == 'accounts' ||
          pLower == 'invoices' ||
          pLower == 'payments received' ||
          pLower == 'credit notes' ||
          pLower == 'customers' ||
          pLower == 'expenses' ||
          pLower == 'bills' ||
          pLower == 'vendors' ||
          pLower == 'purchase orders';
    });
  }

  /// Check if the user has access to Projects module
  bool get canAccessProjects {
    if (isSuperAdmin) return true;
    return hasPermission('Projects') || hasPermission('Project');
  }

  /// Check if the user has access to Factory module
  bool get canAccessFactory {
    if (isSuperAdmin) return true;
    return hasPermission('Factory');
  }

  /// Check if the user has at least one of the specified permissions.
  bool hasAnyPermission(List<String> permissions) {
    if (isSuperAdmin) return true;
    return permissions.any(hasPermission);
  }

  /// Returns true when an employee status represents a non-active state
  /// (Inactive, Suspended, Archived, or Deleted) that should be excluded from
  /// Attendance Management views and stats.
  static bool isStatusInactive(String? rawStatus) {
    final normalized = (rawStatus ?? '').trim().toLowerCase();
    return normalized == 'inactive' ||
        normalized == 'suspended' ||
        normalized == 'archived' ||
        normalized == 'deleted';
  }

  /// Whether this employee should be shown and counted in Attendance Management.
  bool get isActiveForAttendance => !isStatusInactive(status);

  static const List<String> allSidebarPermissions = [
    'Home',
    'Organization Management',
    'Organization Structure',
    'Hierarchy',
    'Responses',
    'Employee Management',
    'Attendance',
    'Attendance Management',
    'Attendance Settings',
    'On-Duty',
    'On-Duty Management',
    'My Tasks',
    'Time Clocking',
    'Tasks and Clocking Management',
    'Site Visit Attendance',
    'Site Visit Attendance Management',
    'Leave Management',
    'Permission',
    'Permission Management',
    'Salary Settings',
    'Asset Settings',
    'Asset Management',
    'My Asset',
    'Loan',
    'Fund Requester',
    'Incentive Request',
    'Incentive Management',
    'My Exit',
    'Exit Management',
    'My Payslips',
    'Payroll',
    'Payroll History',
    'Payroll Settings',
    'Loan Management',
    'Items',
    'Inventory Adjustments',
    'Customers',
    'Quotes',
    'Sales Orders',
    'Invoices',
    'Delivery Challans',
    'Payments Received',
    'Credit Notes',
    'e-Way Bills',
    'Vendors',
    'Expenses',
    'Purchase Orders',
    'Bills',
    'Projects',
  ];

  static const Map<String, List<String>> sidebarPermissionsByCategory = {
    'OVERVIEW': ['Home'],
    'ORGANIZATION': [
      'Organization Management',
      'Organization Structure',
      'Hierarchy',
    ],
    'EMPLOYEE': [
      'Responses',
      'Employee Management',
      'Attendance',
      'Attendance Management',
      'Attendance Settings',
      'On-Duty',
      'On-Duty Management',
      'My Tasks',
      'Time Clocking',
      'Tasks and Clocking Management',
      'Site Visit Attendance',
      'Site Visit Attendance Management',
      'Leave Management',
      'Permission',
      'Permission Management',
      'Salary Settings',
      'Asset Settings',
      'Asset Management',
      'My Asset',
      'Loan',
      'Fund Requester',
      'Incentive Request',
      'Incentive Management',
      'My Exit',
      'Exit Management',
      'My Payslips',
    ],
    'PAYROLL MANAGEMENT': ['Payroll', 'Payroll History', 'Payroll Settings'],
    'LOAN MANAGEMENT': ['Loan Management'],
    'STOCK': ['Items', 'Inventory Adjustments'],
    'SALES': [
      'Customers',
      'Quotes',
      'Sales Orders',
      'Invoices',
      'Delivery Challans',
      'Payments Received',
      'Credit Notes',
      'e-Way Bills',
    ],
    'PURCHASE': ['Vendors', 'Expenses', 'Purchase Orders', 'Bills'],
    'PROJECTS': ['Projects'],
  };

  static const List<String> departmentOptions = [
    'Engineering',
    'Production',
    'Quality Assurance',
    'Projects',
    'Purchase & Procurement',
    'Sales & Marketing',
    'Human Resources',
    'Finance & Accounts',
    'Administration',
    'Information Technology',
    'Admin Support',
    'Management',
    'Finance',
    'Project',
    'Execution',
    'Business Development',
    'Production Unit',
    'Production Support',
    'Labour',
    'Others',
  ];

  static const List<String> designationOptions = [
    'Design Engineer',
    'Senior Design Engineer',
    'Engineering Manager',
    'Mechanical Engineer',
    'Electrical Engineer',
    'Junior Engineer',
    'CAD Engineer',
    'Production Manager',
    'Production Engineer',
    'Production Supervisor',
    'Machine Operator',
    'Production Trainee',
    'Quality Manager',
    'Quality Engineer',
    'Quality Inspector',
    'QA Executive',
    'Project Manager',
    'Project Engineer',
    'Project Coordinator',
    'Site Engineer',
    'HR Manager',
    'HR Executive',
    'HR Coordinator',
    'HR Trainee',
    'Finance Manager',
    'Senior Accountant',
    'Accountant',
    'Accounts Executive',
    'IT Manager',
    'Software Developer',
    'System Administrator',
    'IT Support Executive',
    'Coordinator',
    'Finance Head',
    'Sr. Accountant',
    'Admin Assistant',
    'Office Assistant',
    'Sales Executive',
    'Company Director',
    'Manager',
    'Site Coordinator',
    'Sr. Site Coordinator',
    'Rig Operator',
    'Bore Path Specialist',
    'Site Coordinator - Trainee',
    'Tracker',
    'Sr. Project Coordinator',
    'Business Development Executive',
    'Driver',
    'Accounts Assistant',
    'Assistant Manager',
    'Lathe Operator',
    'Welder',
    'Milling and Lathe Operator',
    'Technical Head',
    'Operator',
    'Sr. Labourer',
    'Trainee',
    'Cook',
    'Executive',
    'Helper',
    'Consultant',
    'Project Lead',
    'Back Office - Executive',
    'Associate',
    'VMC Programmer',
    'Store In-Charge',
    'Relationship Manager',
    'CNC Programmer',
    'CNC Operator',
    'VMC Operator',
    'Fitter',
    'Grinder',
    'Rigger',
    'Purchase Executive',
    'Milling Operator',
    'Factory Coordinator',
    'CAD Designer',
    'Project Assistant',
    'Sr. Admin Executive',
    'Junior Accountant',
    'Supervisor',
    'Factory Manager',
  ];

  static const List<String> leaveTypeOptions = [
    'As Needed',
    'Manual Allocation',
    'No Leave',
  ];

  final int id;
  final String employeeId;
  final String employeeUid;
  final String employeeUuid;
  final String employeeCode;
  final String firstName;
  final String lastName;
  final String emailAddress;
  final String phoneNumber;
  final String gender;
  final String dob;
  final String organizationId;
  final String organizationName;
  final String department;
  final String designation;
  final String employmentType;
  final String joiningDate;
  final String status;

  final String bloodGroup;
  final String userType;
  final String contractEndDate;
  final String profileImageUrl;
  final String profileImagePublicId;
  final String profileImageFolder;

  final String street;
  final String city;
  final String state;
  final String postalCode;
  final String country;

  final String permanentAddress;
  final String permanentState;
  final String permanentCity;
  final String permanentDistrict;
  final String permanentPincode;
  final String permanentCountry;
  final bool sameAsPermanent;
  final String presentAddress;
  final String presentState;
  final String presentCity;
  final String presentDistrict;
  final String presentPincode;
  final String presentCountry;

  final String educationDegree;
  final String educationInstitution;
  final String educationYear;
  final String educationGrade;
  final String educationListJson;
  final String educationType;

  final String experienceCompany;
  final String experienceRole;
  final String experienceYears;
  final String experienceListJson;

  final String originalDob;
  final String personalMobile;
  final String passportNumber;
  final String drivingLicenseNumber;
  final String drivingLicenseBatch;
  final String healthIssues;
  final String emergencyName;
  final String emergencyMobile;
  final String referredByName;
  final String referredByMobile;
  final String fatherName;
  final String motherName;
  final String maritalStatus;
  final String spouseName;
  final String kids1Name;
  final String kids2Name;
  final String kids3Name;

  final String bankAccountHolder;
  final String bankName;
  final String bankAccountNumber;
  final String bankIfsc;
  final String bankBranch;
  final String bankAccountType;

  final String panNumber;
  final String aadhaarNumber;
  final String eduCertificatesUrl;
  final String bloodGroupReport;
  final String documentListJson;

  final String facebookUrl;
  final String twitterUrl;
  final String linkedinUrl;
  final String googleUrl;

  final String personalHistoryDetails;
  final bool hasCriminalCases;
  final String criminalCaseDetails;

  final String salaryType;
  final double salaryBasic;
  final double salaryHra;
  final double salaryEducationAllowance;
  final double salarySpecialAllowance;
  final double salaryTravelAllowance;
  final double salaryOtherAllowance;
  final double salaryAllowances;
  final double salaryTax;
  final double salaryPf;
  final double salaryEsi;
  final double salaryEsiEmployer;
  final double salaryProfessionalTax;
  final double salaryTotalCtc;

  final String insurancePolicyNo;
  final String insuranceProvider;
  final double insuranceCoverage;

  final String pfNumber;
  final String pfUan;
  final String esiNumber;

  final String leaveDetails;
  final String inTime;
  final String outTime;
  final String leaveType;
  final String leaveAllocationFrequency;
  final double allowedLeaves;
  final double monthlyLeaveAllowance;
  final double monthlyPermissionLimitHours;
  final double dailyPermissionLimitHours;
  final String effectiveDate;
  final bool requiresLeaveApproval;
  final String companyAssets;

  final String reportingManager;
  final String reportingManagerId;
  final String businessUnit;
  final String workLocation;
  final String workScheduleType;
  final String reportingManagerTitle;
  final String adminName;
  final String coordinatorName;
  final String coordinatorPhone;
  final String weeklyOffDay;
  final String teamName;

  final String disciplinaryRecords;
  final String temporaryPassword;
  final String passwordHash;
  final String encryptedPassword;
  final List<String> accessPermissions;

  final double requiredWorkingHours;
  final bool isStaticEmployee;
  final bool isDynamicEmployee;
  final double siteLatitude;
  final double siteLongitude;
  final int siteAllowedRadiusMeters;
  final bool siteRequireGpsVerification;

  String get fullName => '$firstName $lastName'.trim();
  String get name => fullName;

  String get leavePolicy => leaveType.isNotEmpty ? leaveType : 'As Needed';
  double get monthlyLeaveAllowanceVal => monthlyLeaveAllowance > 0
      ? monthlyLeaveAllowance
      : (allowedLeaves > 0 ? allowedLeaves : 3.0);

  List<EducationItem> get educationItems {
    if (educationListJson.isEmpty) return [];
    try {
      final decoded = jsonDecode(educationListJson) as List;
      return decoded
          .map((e) => EducationItem.fromMap(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  List<ExperienceItem> get experienceItems {
    if (experienceListJson.isEmpty) return [];
    try {
      final decoded = jsonDecode(experienceListJson) as List;
      return decoded
          .map((e) => ExperienceItem.fromMap(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  List<DocumentItem> get documentItems {
    if (documentListJson.isEmpty) return [];
    try {
      final decoded = jsonDecode(documentListJson) as List;
      return decoded
          .map((e) => DocumentItem.fromMap(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Map<String, dynamic> toMap() {
    final resolvedCode =
        employeeCode.trim().isNotEmpty ? employeeCode.trim() : employeeId.trim();
    return {
      if (id != 0) 'id': id,
      'employee_id': employeeId,
      if (resolvedCode.isNotEmpty) 'employee_code': resolvedCode,
      if (employeeUuid.isNotEmpty) 'employee_uuid': employeeUuid,
      'first_name': firstName,
      'last_name': lastName,
      'email_address': emailAddress,
      'phone_number': phoneNumber,
      'gender': gender,
      'dob': dob,
      if (employeeUid.isNotEmpty) 'employee_uid': employeeUid,
      if (organizationId.isNotEmpty) 'organization_id': organizationId,
      'organization_name': organizationName,
      'department': department,
      'designation': designation,
      'employment_type': employmentType,
      'joining_date': joiningDate,
      'status': status,
      'blood_group': bloodGroup,
      'user_type': userType,
      'contract_end_date': contractEndDate,
      'profile_image_url': profileImageUrl,
      'profile_image_public_id': profileImagePublicId,
      'profile_image_folder': profileImageFolder,
      'street': street,
      'city': city,
      'state': state,
      'postal_code': postalCode,
      'country': country,
      'permanent_address': permanentAddress,
      'permanent_state': permanentState,
      'permanent_city': permanentCity,
      'permanent_district': permanentDistrict,
      'permanent_pincode': permanentPincode,
      'permanent_country': permanentCountry,
      'same_as_permanent': sameAsPermanent ? 1 : 0,
      'present_address': presentAddress,
      'present_state': presentState,
      'present_city': presentCity,
      'present_district': presentDistrict,
      'present_pincode': presentPincode,
      'present_country': presentCountry,
      'education_degree': educationDegree,
      'education_institution': educationInstitution,
      'education_year': educationYear,
      'education_grade': educationGrade,
      'education_list_json': educationListJson,
      'education_type': educationType,
      'experience_company': experienceCompany,
      'experience_role': experienceRole,
      'experience_years': experienceYears,
      'experience_list_json': experienceListJson,
      'original_dob': originalDob,
      'personal_mobile': personalMobile,
      'passport_number': passportNumber,
      'driving_license_number': drivingLicenseNumber,
      'driving_license_batch': drivingLicenseBatch,
      'health_issues': healthIssues,
      'emergency_name': emergencyName,
      'emergency_mobile': emergencyMobile,
      'referred_by_name': referredByName,
      'referred_by_mobile': referredByMobile,
      'father_name': fatherName,
      'mother_name': motherName,
      'marital_status': maritalStatus,
      'spouse_name': spouseName,
      'kids1_name': kids1Name,
      'kids2_name': kids2Name,
      'kids3_name': kids3Name,
      'bank_account_holder': bankAccountHolder,
      'bank_name': bankName,
      'bank_account_number': bankAccountNumber,
      'bank_ifsc': bankIfsc,
      'bank_branch': bankBranch,
      'bank_account_type': bankAccountType,
      'pan_number': panNumber,
      'aadhaar_number': aadhaarNumber,
      'edu_certificates_url': eduCertificatesUrl,
      'blood_group_report': bloodGroupReport,
      'document_list_json': documentListJson,
      'facebook_url': facebookUrl,
      'twitter_url': twitterUrl,
      'linkedin_url': linkedinUrl,
      'google_url': googleUrl,
      'personal_history_details': personalHistoryDetails,
      'has_criminal_cases': hasCriminalCases ? 1 : 0,
      'criminal_case_details': criminalCaseDetails,
      'salary_type': salaryType,
      'salary_basic': salaryBasic,
      'salary_hra': salaryHra,
      'salary_education_allowance': salaryEducationAllowance,
      'salary_special_allowance': salarySpecialAllowance,
      'salary_travel_allowance': salaryTravelAllowance,
      'salary_other_allowance': salaryOtherAllowance,
      'salary_allowances': salaryAllowances,
      'salary_tax': salaryTax,
      'salary_pf': salaryPf,
      'salary_esi': salaryEsi,
      'salary_esi_employer': salaryEsiEmployer,
      'salary_professional_tax': salaryProfessionalTax,
      'salary_total_ctc': salaryTotalCtc,
      'insurance_policy_no': insurancePolicyNo,
      'insurance_provider': insuranceProvider,
      'insurance_coverage': insuranceCoverage,
      'pf_number': pfNumber,
      'pf_uan': pfUan,
      'esi_number': esiNumber,
      'leave_details': leaveDetails,
      'in_time': inTime,
      'out_time': outTime,
      'leave_type': leaveType,
      'leave_allocation_frequency': leaveAllocationFrequency,
      'allowed_leaves': allowedLeaves,
      'monthly_leave_allowance': monthlyLeaveAllowance,
      'monthly_permission_limit_hours': monthlyPermissionLimitHours,
      'daily_permission_limit_hours': dailyPermissionLimitHours,
      'effective_date': effectiveDate,
      'requires_leave_approval': requiresLeaveApproval ? 1 : 0,
      'company_assets': companyAssets,
      'reporting_manager': reportingManager,
      'reporting_manager_id': reportingManagerId,
      'business_unit': businessUnit,
      'work_location': workLocation,
      'work_schedule_type': workScheduleType,
      'reporting_manager_title': reportingManagerTitle,
      'admin_name': adminName,
      'coordinator_name': coordinatorName,
      'coordinator_phone': coordinatorPhone,
      'weekly_off_day': weeklyOffDay,
      'team_name': teamName,
      'disciplinary_records': disciplinaryRecords,
      'temporary_password': temporaryPassword,
      'password_hash': passwordHash,
      'encrypted_password': encryptedPassword,
      'access_permissions': jsonEncode(accessPermissions),
      'required_working_hours': requiredWorkingHours,
      'is_static_employee': isStaticEmployee ? 1 : 0,
      'is_dynamic_employee': isDynamicEmployee ? 1 : 0,
      'site_latitude': siteLatitude,
      'site_longitude': siteLongitude,
      'site_allowed_radius_meters': siteAllowedRadiusMeters,
      'site_require_gps_verification': siteRequireGpsVerification ? 1 : 0,
    };
  }

  String toJson() => jsonEncode(toMap());

  factory Employee.fromJson(String source) =>
      Employee.fromMap(jsonDecode(source) as Map<String, dynamic>);

  factory Employee.fromMap(Map<String, dynamic> map) {
    final rawEmpId = (map['employee_id'] ?? '').toString().trim();
    final rawEmpCode = (map['employee_code'] ?? '').toString().trim();
    return Employee(
      id: map['id'] as int? ?? 0,
      employeeId: rawEmpId.isNotEmpty ? rawEmpId : rawEmpCode,
      employeeUid: (map['employee_uid'] ?? map['uid'] ?? '').toString().trim(),
      employeeUuid: (map['employee_uuid'] ?? '').toString().trim(),
      employeeCode: rawEmpCode.isNotEmpty ? rawEmpCode : rawEmpId,
      firstName: map['first_name'] as String? ?? '',
      lastName: map['last_name'] as String? ?? '',
      emailAddress: map['email_address'] as String? ?? '',
      phoneNumber: map['phone_number'] as String? ?? '',
      gender: map['gender'] as String? ?? '',
      dob: map['dob'] as String? ?? '',
      organizationId:
          (map['organization_id'] ?? map['organizationId'] ?? map['org_id'])
              ?.toString() ??
          '',
      organizationName:
          (map['organization_name'] ??
                  map['organizationName'] ??
                  map['org_name'] ??
                  map['orgName'] ??
                  map['organization'])
              ?.toString() ??
          '',
      department: map['department'] as String? ?? '',
      designation: map['designation'] as String? ?? '',
      employmentType: map['employment_type'] as String? ?? 'Full-Time',
      joiningDate: map['joining_date'] as String? ?? '',
      status: map['status'] as String? ?? 'Active',
      bloodGroup: map['blood_group'] as String? ?? '',
      userType: (map['user_type'] ?? map['userType']) as String? ?? 'EMPLOYEE',
      contractEndDate: map['contract_end_date'] as String? ?? '',
      profileImageUrl:
          (map['profile_image_url'] ??
                  map['profileImageUrl'] ??
                  map['photo_url'] ??
                  map['photoUrl'] ??
                  map['profile_image'] ??
                  map['profileImage'])
              as String? ??
          '',
      profileImagePublicId: map['profile_image_public_id'] as String? ?? '',
      profileImageFolder: map['profile_image_folder'] as String? ?? '',
      street: map['street'] as String? ?? '',
      city: map['city'] as String? ?? '',
      state: map['state'] as String? ?? '',
      postalCode: map['postal_code'] as String? ?? '',
      country: map['country'] as String? ?? 'India',
      permanentAddress: map['permanent_address'] as String? ?? '',
      permanentState:
          (map['permanent_state'] ?? map['permanentState']) as String? ?? '',
      permanentCity: map['permanent_city'] as String? ?? '',
      permanentDistrict:
          (map['permanent_district'] ?? map['permanentDistrict']) as String? ??
          '',
      permanentPincode:
          (map['permanent_pincode'] ??
                  map['permanentPincode'] ??
                  map['postal_code'])
              as String? ??
          '',
      permanentCountry: map['permanent_country'] as String? ?? 'India',
      sameAsPermanent:
          map['same_as_permanent'] == 1 || map['same_as_permanent'] == true,
      presentAddress: map['present_address'] as String? ?? '',
      presentState:
          (map['present_state'] ?? map['presentState']) as String? ?? '',
      presentCity: map['present_city'] as String? ?? '',
      presentDistrict:
          (map['present_district'] ?? map['presentDistrict']) as String? ?? '',
      presentPincode:
          (map['present_pincode'] ?? map['presentPincode']) as String? ?? '',
      presentCountry: map['present_country'] as String? ?? 'India',
      educationDegree: map['education_degree'] as String? ?? '',
      educationInstitution: map['education_institution'] as String? ?? '',
      educationYear: map['education_year'] as String? ?? '',
      educationGrade: map['education_grade'] as String? ?? '',
      educationListJson: map['education_list_json'] as String? ?? '',
      educationType:
          (map['education_type'] ?? map['educationType']) as String? ??
          'Employee',
      experienceCompany: map['experience_company'] as String? ?? '',
      experienceRole: map['experience_role'] as String? ?? '',
      experienceYears: map['experience_years'] as String? ?? '',
      experienceListJson: map['experience_list_json'] as String? ?? '',
      originalDob: map['original_dob'] as String? ?? '',
      personalMobile: map['personal_mobile'] as String? ?? '',
      passportNumber: map['passport_number'] as String? ?? '',
      drivingLicenseNumber: map['driving_license_number'] as String? ?? '',
      drivingLicenseBatch: map['driving_license_batch'] as String? ?? '',
      healthIssues: map['health_issues'] as String? ?? '',
      emergencyName: map['emergency_name'] as String? ?? '',
      emergencyMobile: map['emergency_mobile'] as String? ?? '',
      referredByName: map['referred_by_name'] as String? ?? '',
      referredByMobile: map['referred_by_mobile'] as String? ?? '',
      fatherName: map['father_name'] as String? ?? '',
      motherName: map['mother_name'] as String? ?? '',
      maritalStatus: map['marital_status'] as String? ?? 'Unmarried',
      spouseName: map['spouse_name'] as String? ?? '',
      kids1Name: map['kids1_name'] as String? ?? '',
      kids2Name: map['kids2_name'] as String? ?? '',
      kids3Name: map['kids3_name'] as String? ?? '',
      bankAccountHolder: map['bank_account_holder'] as String? ?? '',
      bankName: map['bank_name'] as String? ?? '',
      bankAccountNumber: map['bank_account_number'] as String? ?? '',
      bankIfsc: map['bank_ifsc'] as String? ?? '',
      bankBranch: map['bank_branch'] as String? ?? '',
      bankAccountType: map['bank_account_type'] as String? ?? 'Savings',
      panNumber: map['pan_number'] as String? ?? '',
      aadhaarNumber: map['aadhaar_number'] as String? ?? '',
      eduCertificatesUrl: map['edu_certificates_url'] as String? ?? '',
      bloodGroupReport: map['blood_group_report'] as String? ?? '',
      documentListJson: map['document_list_json'] as String? ?? '',
      facebookUrl: map['facebook_url'] as String? ?? '',
      twitterUrl: map['twitter_url'] as String? ?? '',
      linkedinUrl: map['linkedin_url'] as String? ?? '',
      googleUrl: map['google_url'] as String? ?? '',
      personalHistoryDetails: map['personal_history_details'] as String? ?? '',
      hasCriminalCases:
          map['has_criminal_cases'] == 1 || map['has_criminal_cases'] == true,
      criminalCaseDetails: map['criminal_case_details'] as String? ?? '',
      salaryType: map['salary_type'] as String? ?? 'Monthly',
      salaryBasic: (map['salary_basic'] as num?)?.toDouble() ?? 0.0,
      salaryHra: (map['salary_hra'] as num?)?.toDouble() ?? 0.0,
      salaryEducationAllowance:
          (map['salary_education_allowance'] as num?)?.toDouble() ?? 0.0,
      salarySpecialAllowance:
          (map['salary_special_allowance'] as num?)?.toDouble() ?? 0.0,
      salaryTravelAllowance:
          (map['salary_travel_allowance'] as num?)?.toDouble() ?? 0.0,
      salaryOtherAllowance:
          (map['salary_other_allowance'] as num?)?.toDouble() ?? 0.0,
      salaryAllowances: (map['salary_allowances'] as num?)?.toDouble() ?? 0.0,
      salaryTax: (map['salary_tax'] as num?)?.toDouble() ?? 0.0,
      salaryPf: (map['salary_pf'] as num?)?.toDouble() ?? 0.0,
      salaryEsi: (map['salary_esi'] as num?)?.toDouble() ?? 0.0,
      salaryEsiEmployer:
          (map['salary_esi_employer'] as num?)?.toDouble() ?? 0.0,
      salaryProfessionalTax:
          (map['salary_professional_tax'] as num?)?.toDouble() ?? 0.0,
      salaryTotalCtc: (map['salary_total_ctc'] as num?)?.toDouble() ?? 0.0,
      insurancePolicyNo: map['insurance_policy_no'] as String? ?? '',
      insuranceProvider: map['insurance_provider'] as String? ?? '',
      insuranceCoverage: (map['insurance_coverage'] as num?)?.toDouble() ?? 0.0,
      pfNumber: map['pf_number'] as String? ?? '',
      pfUan: map['pf_uan'] as String? ?? '',
      esiNumber: map['esi_number'] as String? ?? '',
      leaveDetails: map['leave_details'] as String? ?? '',
      inTime:
          (map['in_time'] ??
                  map['inTime'] ??
                  map['in_time_slot'] ??
                  map['shift_in_time'])
              as String? ??
          '',
      outTime:
          (map['out_time'] ??
                  map['outTime'] ??
                  map['out_time_slot'] ??
                  map['shift_out_time'])
              as String? ??
          '',
      leaveType: map['leave_type'] as String? ?? 'As Needed',
      leaveAllocationFrequency:
          map['leave_allocation_frequency'] as String? ?? 'Monthly',
      allowedLeaves: (map['allowed_leaves'] as num?)?.toDouble() ?? 1.0,
      monthlyLeaveAllowance:
          (map['monthly_leave_allowance'] as num?)?.toDouble() ?? 3.0,
      monthlyPermissionLimitHours:
          (map['monthly_permission_limit_hours'] as num?)?.toDouble() ?? 3.0,
      dailyPermissionLimitHours:
          (map['daily_permission_limit_hours'] as num?)?.toDouble() ?? 1.0,
      effectiveDate: map['effective_date'] as String? ?? '',
      requiresLeaveApproval: () {
        final val = map['requires_leave_approval'];
        if (val is bool) return val;
        if (val is num) return val != 0;
        if (val is String) return val.toLowerCase() == 'true' || val == '1';
        return true;
      }(),
      companyAssets: map['company_assets'] as String? ?? '',
      reportingManager:
          (map['reporting_manager'] ?? map['reportingManager']) as String? ??
          '',
      reportingManagerId:
          (map['reporting_manager_id'] ?? map['reportingManagerId'])
              as String? ??
          '',
      businessUnit: map['business_unit'] as String? ?? '',
      workLocation:
          (map['work_location'] ?? map['workLocation']) as String? ?? '',
      workScheduleType:
          (map['work_schedule_type'] ?? map['workScheduleType']) as String? ??
          'Fixed Schedule',
      reportingManagerTitle:
          ((map['reporting_manager_title'] ?? map['reportingManagerTitle'])
                      as String?)
                  ?.isNotEmpty ==
              true
          ? ((map['reporting_manager_title'] ?? map['reportingManagerTitle'])
                as String)
          : 'Managing Director',
      adminName: (map['admin_name'] as String?)?.isNotEmpty == true
          ? map['admin_name'] as String
          : '',
      coordinatorName: (map['coordinator_name'] as String?)?.isNotEmpty == true
          ? map['coordinator_name'] as String
          : '',
      coordinatorPhone:
          (map['coordinator_phone'] as String?)?.isNotEmpty == true
          ? map['coordinator_phone'] as String
          : '',
      weeklyOffDay: map['weekly_off_day'] as String? ?? '',
      teamName: map['team_name'] as String? ?? '',
      disciplinaryRecords: map['disciplinary_records'] as String? ?? '',
      temporaryPassword: map['temporary_password'] as String? ?? '',
      passwordHash: map['password_hash'] as String? ?? '',
      encryptedPassword: map['encrypted_password'] as String? ?? '',
      accessPermissions: () {
        final raw = map['access_permissions'] ?? map['accessPermissions'];
        if (raw == null) return <String>[];
        if (raw is List) {
          return raw.map((e) => e.toString()).toList();
        }
        if (raw is String && raw.isNotEmpty) {
          try {
            final decoded = jsonDecode(raw);
            if (decoded is List) {
              return decoded.map((e) => e.toString()).toList();
            }
          } catch (_) {}
        }
        return <String>[];
      }(),
      requiredWorkingHours:
          (map['required_working_hours'] ?? map['requiredWorkingHours'] as num?)
              ?.toDouble() ??
          9.0,
      isStaticEmployee: () {
        final valStatic = map['is_static_employee'] ?? map['isStaticEmployee'];
        final valDynamic =
            map['is_dynamic_employee'] ?? map['isDynamicEmployee'];
        bool? isStatic;
        if (valStatic is bool) {
          isStatic = valStatic;
        } else if (valStatic is num) {
          isStatic = valStatic != 0;
        } else if (valStatic is String) {
          isStatic = valStatic.toLowerCase() == 'true' || valStatic == '1';
        }

        bool? isDynamic;
        if (valDynamic is bool) {
          isDynamic = valDynamic;
        } else if (valDynamic is num) {
          isDynamic = valDynamic != 0;
        } else if (valDynamic is String) {
          isDynamic = valDynamic.toLowerCase() == 'true' || valDynamic == '1';
        }

        if ((isStatic == true && isDynamic == true) ||
            (isStatic == false && isDynamic == false) ||
            (isStatic == null && isDynamic == null)) {
          final inTime = (map['in_time'] ?? map['inTime'] as String? ?? '')
              .toString()
              .trim();
          final outTime = (map['out_time'] ?? map['outTime'] as String? ?? '')
              .toString()
              .trim();
          if (inTime.isNotEmpty || outTime.isNotEmpty) {
            return true;
          }
          return false;
        }
        return isStatic ?? false;
      }(),
      isDynamicEmployee: () {
        final valStatic = map['is_static_employee'] ?? map['isStaticEmployee'];
        final valDynamic =
            map['is_dynamic_employee'] ?? map['isDynamicEmployee'];
        bool? isStatic;
        if (valStatic is bool) {
          isStatic = valStatic;
        } else if (valStatic is num) {
          isStatic = valStatic != 0;
        } else if (valStatic is String) {
          isStatic = valStatic.toLowerCase() == 'true' || valStatic == '1';
        }

        bool? isDynamic;
        if (valDynamic is bool) {
          isDynamic = valDynamic;
        } else if (valDynamic is num) {
          isDynamic = valDynamic != 0;
        } else if (valDynamic is String) {
          isDynamic = valDynamic.toLowerCase() == 'true' || valDynamic == '1';
        }

        if ((isStatic == true && isDynamic == true) ||
            (isStatic == false && isDynamic == false) ||
            (isStatic == null && isDynamic == null)) {
          final inTime = (map['in_time'] ?? map['inTime'] as String? ?? '')
              .toString()
              .trim();
          final outTime = (map['out_time'] ?? map['outTime'] as String? ?? '')
              .toString()
              .trim();
          if (inTime.isNotEmpty || outTime.isNotEmpty) {
            return false;
          }
          return true;
        }
        return isDynamic ?? false;
      }(),
      siteLatitude:
          (map['site_latitude'] ?? map['siteLatitude'] as num?)?.toDouble() ??
          0.0,
      siteLongitude:
          (map['site_longitude'] ?? map['siteLongitude'] as num?)?.toDouble() ??
          0.0,
      siteAllowedRadiusMeters:
          ((map['site_allowed_radius_meters'] ?? map['siteAllowedRadiusMeters'])
                  as num?)
              ?.toInt() ??
          15,
      siteRequireGpsVerification: () {
        final val =
            map['site_require_gps_verification'] ??
            map['siteRequireGpsVerification'];
        if (val is bool) return val;
        if (val is num) return val != 0;
        if (val is String) return val.toLowerCase() == 'true' || val == '1';
        return true;
      }(),
    );
  }

  Employee copyWith({
    int? id,
    String? employeeId,
    String? employeeUid,
    String? employeeUuid,
    String? employeeCode,
    String? firstName,
    String? lastName,
    String? emailAddress,
    String? phoneNumber,
    String? gender,
    String? dob,
    String? organizationId,
    String? organizationName,
    String? department,
    String? designation,
    String? employmentType,
    String? joiningDate,
    String? status,
    String? bloodGroup,
    String? userType,
    String? contractEndDate,
    String? profileImageUrl,
    String? profileImagePublicId,
    String? profileImageFolder,
    String? street,
    String? city,
    String? state,
    String? postalCode,
    String? country,
    String? permanentAddress,
    String? permanentState,
    String? permanentCity,
    String? permanentDistrict,
    String? permanentPincode,
    String? permanentCountry,
    bool? sameAsPermanent,
    String? presentAddress,
    String? presentState,
    String? presentCity,
    String? presentDistrict,
    String? presentPincode,
    String? presentCountry,
    String? educationDegree,
    String? educationInstitution,
    String? educationYear,
    String? educationGrade,
    String? educationListJson,
    String? educationType,
    String? experienceCompany,
    String? experienceRole,
    String? experienceYears,
    String? experienceListJson,
    String? originalDob,
    String? personalMobile,
    String? passportNumber,
    String? drivingLicenseNumber,
    String? drivingLicenseBatch,
    String? healthIssues,
    String? emergencyName,
    String? emergencyMobile,
    String? referredByName,
    String? referredByMobile,
    String? fatherName,
    String? motherName,
    String? maritalStatus,
    String? spouseName,
    String? kids1Name,
    String? kids2Name,
    String? kids3Name,
    String? bankAccountHolder,
    String? bankName,
    String? bankAccountNumber,
    String? bankIfsc,
    String? bankBranch,
    String? bankAccountType,
    String? panNumber,
    String? aadhaarNumber,
    String? eduCertificatesUrl,
    String? bloodGroupReport,
    String? documentListJson,
    String? facebookUrl,
    String? twitterUrl,
    String? linkedinUrl,
    String? googleUrl,
    String? personalHistoryDetails,
    bool? hasCriminalCases,
    String? criminalCaseDetails,
    double? salaryBasic,
    double? salaryHra,
    double? salaryEducationAllowance,
    double? salarySpecialAllowance,
    double? salaryTravelAllowance,
    double? salaryOtherAllowance,
    double? salaryAllowances,
    double? salaryTax,
    double? salaryPf,
    double? salaryEsi,
    double? salaryEsiEmployer,
    double? salaryProfessionalTax,
    double? salaryTotalCtc,
    String? insurancePolicyNo,
    String? insuranceProvider,
    double? insuranceCoverage,
    String? pfNumber,
    String? pfUan,
    String? esiNumber,
    String? leaveDetails,
    String? inTime,
    String? outTime,
    String? leaveType,
    String? leaveAllocationFrequency,
    double? allowedLeaves,
    String? effectiveDate,
    bool? requiresLeaveApproval,
    String? companyAssets,
    String? reportingManager,
    String? reportingManagerId,
    String? businessUnit,
    String? workLocation,
    String? workScheduleType,
    String? reportingManagerTitle,
    String? adminName,
    String? coordinatorName,
    String? coordinatorPhone,
    String? weeklyOffDay,
    String? teamName,
    String? disciplinaryRecords,
    String? temporaryPassword,
    String? passwordHash,
    String? encryptedPassword,
    List<String>? accessPermissions,
    double? requiredWorkingHours,
    bool? isStaticEmployee,
    bool? isDynamicEmployee,
    double? siteLatitude,
    double? siteLongitude,
    int? siteAllowedRadiusMeters,
    bool? siteRequireGpsVerification,
  }) {
    return Employee(
      id: id ?? this.id,
      employeeId: employeeId ?? this.employeeId,
      employeeUid: employeeUid ?? this.employeeUid,
      employeeUuid: employeeUuid ?? this.employeeUuid,
      employeeCode: employeeCode ?? this.employeeCode,
      firstName: firstName ?? this.firstName,
      lastName: lastName ?? this.lastName,
      emailAddress: emailAddress ?? this.emailAddress,
      phoneNumber: phoneNumber ?? this.phoneNumber,
      gender: gender ?? this.gender,
      dob: dob ?? this.dob,
      organizationId: organizationId ?? this.organizationId,
      organizationName: organizationName ?? this.organizationName,
      department: department ?? this.department,
      designation: designation ?? this.designation,
      employmentType: employmentType ?? this.employmentType,
      joiningDate: joiningDate ?? this.joiningDate,
      status: status ?? this.status,
      bloodGroup: bloodGroup ?? this.bloodGroup,
      userType: userType ?? this.userType,
      contractEndDate: contractEndDate ?? this.contractEndDate,
      profileImageUrl: profileImageUrl ?? this.profileImageUrl,
      profileImagePublicId: profileImagePublicId ?? this.profileImagePublicId,
      profileImageFolder: profileImageFolder ?? this.profileImageFolder,
      street: street ?? this.street,
      city: city ?? this.city,
      state: state ?? this.state,
      postalCode: postalCode ?? this.postalCode,
      country: country ?? this.country,
      permanentAddress: permanentAddress ?? this.permanentAddress,
      permanentState: permanentState ?? this.permanentState,
      permanentCity: permanentCity ?? this.permanentCity,
      permanentDistrict: permanentDistrict ?? this.permanentDistrict,
      permanentPincode: permanentPincode ?? this.permanentPincode,
      permanentCountry: permanentCountry ?? this.permanentCountry,
      sameAsPermanent: sameAsPermanent ?? this.sameAsPermanent,
      presentAddress: presentAddress ?? this.presentAddress,
      presentState: presentState ?? this.presentState,
      presentCity: presentCity ?? this.presentCity,
      presentDistrict: presentDistrict ?? this.presentDistrict,
      presentPincode: presentPincode ?? this.presentPincode,
      presentCountry: presentCountry ?? this.presentCountry,
      educationDegree: educationDegree ?? this.educationDegree,
      educationInstitution: educationInstitution ?? this.educationInstitution,
      educationYear: educationYear ?? this.educationYear,
      educationGrade: educationGrade ?? this.educationGrade,
      educationListJson: educationListJson ?? this.educationListJson,
      educationType: educationType ?? this.educationType,
      experienceCompany: experienceCompany ?? this.experienceCompany,
      experienceRole: experienceRole ?? this.experienceRole,
      experienceYears: experienceYears ?? this.experienceYears,
      experienceListJson: experienceListJson ?? this.experienceListJson,
      originalDob: originalDob ?? this.originalDob,
      personalMobile: personalMobile ?? this.personalMobile,
      passportNumber: passportNumber ?? this.passportNumber,
      drivingLicenseNumber: drivingLicenseNumber ?? this.drivingLicenseNumber,
      drivingLicenseBatch: drivingLicenseBatch ?? this.drivingLicenseBatch,
      healthIssues: healthIssues ?? this.healthIssues,
      emergencyName: emergencyName ?? this.emergencyName,
      emergencyMobile: emergencyMobile ?? this.emergencyMobile,
      referredByName: referredByName ?? this.referredByName,
      referredByMobile: referredByMobile ?? this.referredByMobile,
      fatherName: fatherName ?? this.fatherName,
      motherName: motherName ?? this.motherName,
      maritalStatus: maritalStatus ?? this.maritalStatus,
      spouseName: spouseName ?? this.spouseName,
      kids1Name: kids1Name ?? this.kids1Name,
      kids2Name: kids2Name ?? this.kids2Name,
      kids3Name: kids3Name ?? this.kids3Name,
      bankAccountHolder: bankAccountHolder ?? this.bankAccountHolder,
      bankName: bankName ?? this.bankName,
      bankAccountNumber: bankAccountNumber ?? this.bankAccountNumber,
      bankIfsc: bankIfsc ?? this.bankIfsc,
      bankBranch: bankBranch ?? this.bankBranch,
      bankAccountType: bankAccountType ?? this.bankAccountType,
      panNumber: panNumber ?? this.panNumber,
      aadhaarNumber: aadhaarNumber ?? this.aadhaarNumber,
      eduCertificatesUrl: eduCertificatesUrl ?? this.eduCertificatesUrl,
      bloodGroupReport: bloodGroupReport ?? this.bloodGroupReport,
      documentListJson: documentListJson ?? this.documentListJson,
      facebookUrl: facebookUrl ?? this.facebookUrl,
      twitterUrl: twitterUrl ?? this.twitterUrl,
      linkedinUrl: linkedinUrl ?? this.linkedinUrl,
      googleUrl: googleUrl ?? this.googleUrl,
      personalHistoryDetails:
          personalHistoryDetails ?? this.personalHistoryDetails,
      hasCriminalCases: hasCriminalCases ?? this.hasCriminalCases,
      criminalCaseDetails: criminalCaseDetails ?? this.criminalCaseDetails,
      salaryBasic: salaryBasic ?? this.salaryBasic,
      salaryHra: salaryHra ?? this.salaryHra,
      salaryEducationAllowance:
          salaryEducationAllowance ?? this.salaryEducationAllowance,
      salarySpecialAllowance:
          salarySpecialAllowance ?? this.salarySpecialAllowance,
      salaryTravelAllowance:
          salaryTravelAllowance ?? this.salaryTravelAllowance,
      salaryOtherAllowance: salaryOtherAllowance ?? this.salaryOtherAllowance,
      salaryAllowances: salaryAllowances ?? this.salaryAllowances,
      salaryTax: salaryTax ?? this.salaryTax,
      salaryPf: salaryPf ?? this.salaryPf,
      salaryEsi: salaryEsi ?? this.salaryEsi,
      salaryEsiEmployer: salaryEsiEmployer ?? this.salaryEsiEmployer,
      salaryProfessionalTax:
          salaryProfessionalTax ?? this.salaryProfessionalTax,
      salaryTotalCtc: salaryTotalCtc ?? this.salaryTotalCtc,
      insurancePolicyNo: insurancePolicyNo ?? this.insurancePolicyNo,
      insuranceProvider: insuranceProvider ?? this.insuranceProvider,
      insuranceCoverage: insuranceCoverage ?? this.insuranceCoverage,
      pfNumber: pfNumber ?? this.pfNumber,
      pfUan: pfUan ?? this.pfUan,
      esiNumber: esiNumber ?? this.esiNumber,
      leaveDetails: leaveDetails ?? this.leaveDetails,
      inTime: inTime ?? this.inTime,
      outTime: outTime ?? this.outTime,
      leaveType: leaveType ?? this.leaveType,
      leaveAllocationFrequency:
          leaveAllocationFrequency ?? this.leaveAllocationFrequency,
      allowedLeaves: allowedLeaves ?? this.allowedLeaves,
      effectiveDate: effectiveDate ?? this.effectiveDate,
      requiresLeaveApproval:
          requiresLeaveApproval ?? this.requiresLeaveApproval,
      companyAssets: companyAssets ?? this.companyAssets,
      reportingManager: reportingManager ?? this.reportingManager,
      reportingManagerId: reportingManagerId ?? this.reportingManagerId,
      businessUnit: businessUnit ?? this.businessUnit,
      workLocation: workLocation ?? this.workLocation,
      workScheduleType: workScheduleType ?? this.workScheduleType,
      reportingManagerTitle:
          reportingManagerTitle ?? this.reportingManagerTitle,
      adminName: adminName ?? this.adminName,
      coordinatorName: coordinatorName ?? this.coordinatorName,
      coordinatorPhone: coordinatorPhone ?? this.coordinatorPhone,
      weeklyOffDay: weeklyOffDay ?? this.weeklyOffDay,
      teamName: teamName ?? this.teamName,
      disciplinaryRecords: disciplinaryRecords ?? this.disciplinaryRecords,
      temporaryPassword: temporaryPassword ?? this.temporaryPassword,
      passwordHash: passwordHash ?? this.passwordHash,
      encryptedPassword: encryptedPassword ?? this.encryptedPassword,
      accessPermissions: accessPermissions ?? this.accessPermissions,
      requiredWorkingHours: requiredWorkingHours ?? this.requiredWorkingHours,
      isStaticEmployee: isStaticEmployee ?? this.isStaticEmployee,
      isDynamicEmployee: isDynamicEmployee ?? this.isDynamicEmployee,
      siteLatitude: siteLatitude ?? this.siteLatitude,
      siteLongitude: siteLongitude ?? this.siteLongitude,
      siteAllowedRadiusMeters:
          siteAllowedRadiusMeters ?? this.siteAllowedRadiusMeters,
      siteRequireGpsVerification:
          siteRequireGpsVerification ?? this.siteRequireGpsVerification,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! Employee) return false;
    if (employeeUuid.isNotEmpty && other.employeeUuid.isNotEmpty) {
      return employeeUuid == other.employeeUuid;
    }
    if (employeeUid.isNotEmpty && other.employeeUid.isNotEmpty) {
      return employeeUid == other.employeeUid;
    }
    return (id != 0 && other.id != 0
        ? id == other.id
        : employeeId.trim().toUpperCase() ==
            other.employeeId.trim().toUpperCase());
  }

  @override
  int get hashCode => employeeUuid.isNotEmpty
      ? employeeUuid.hashCode
      : (employeeUid.isNotEmpty
          ? employeeUid.hashCode
          : (id != 0 ? id.hashCode : employeeId.trim().toUpperCase().hashCode));
}
