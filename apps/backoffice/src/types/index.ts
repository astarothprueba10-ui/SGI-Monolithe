export type ModuleKey =
  | 'dashboard'
  | 'projects'
  | 'lots'
  | 'crm'
  | 'marketing'
  | 'web_content'
  | 'sales'
  | 'annulments'
  | 'web_content'
  | 'financing'
  | 'finance'
  | 'advisors'
  | 'hr'
  | 'users'
  | 'roles'
  | 'permissions'
  | 'audit';

export type Action =
  | 'view'
  | 'create'
  | 'edit'
  | 'delete'
  | 'approve'
  | 'annul'
  | 'reject'
  | 'review_finance'
  | 'review_legal'
  | 'export'
  | 'configure'
  | 'activate'
  | 'deactivate'
  | 'assign_role'
  | 'assign_permissions'
  | 'projects_visibility'
  | 'publish';

export type Permission = `${ModuleKey}.${Action}` | 'sales.legal.review'
  | 'crm.scope_all'
  | 'crm.scope_assigned'
  | 'crm.assign_advisor'
  | 'crm.approve_stage_change'
  | 'crm.request_stage_change'
  | 'crm.deactivate_prospect'
  | 'sales.scope_all'
  | 'sales.contract_scope_all'
  | 'sales.approve_reservation_change'
  | 'sales.notify_expiry_all'
  | 'sales.reassign_advisor'
  | 'annulments.scope_all'
  | 'annulments.request_global'
  | 'crm.operate_advisor'
  | 'hr.manage_all'
  | 'hr.approve_reincorporation'
  | 'hr.approve_documents'
  | 'advisors.conditions_view'
  | 'advisors.labor_configure'
  | 'advisors.commercial_configure'
  | 'advisors.attendance_self'
  | 'hr.attendance_self';

export type RoleName =
  | 'Administrador'
  | 'Gerencia'
  | 'Asesor'
  | 'Finanzas'
  | 'Asesoría Legal'
  | 'Marketing'
  | 'RRHH'
  | 'Supervisor comercial';

export interface Role {
  name: RoleName;
  description: string;
  permissions: Permission[];
}

export interface SessionUser {
  id: string;
  name: string;
  email: string;
  jobTitle: string;
  initials: string;
  primaryRole: RoleName;
  roles: RoleName[];
}


export type LotStatus = 'Disponible' | 'Separado' | 'Vendido' | 'Bloqueado' | 'No disponible';
export type PaymentStatus = 'Pagado' | 'Pendiente' | 'Vencido';
export type ReviewStatus = 'En revisión' | 'Aprobado' | 'Rechazado';
export type ActivityStatus = 'Activo' | 'Inactivo';
export type StatusToken = LotStatus | PaymentStatus | ReviewStatus | ActivityStatus;

export interface Project {
  id: string;
  name: string;
  district: string;
  stages: number;
  blocks: number;
  totalLots: number;
  available: number;
  reserved: number;
  sold: number;
  priceFrom: number;
  status: ActivityStatus;
}

export interface Lot {
  id: string;
  code: string;
  projectId: string;
  stage: string;
  block: string;
  type: 'Residencial' | 'Comercial' | 'Esquina' | 'Parque';
  area: number;
  pricePerM2: number;
  price: number;
  status: LotStatus;
  client?: string;
  advisor?: string;
  row: number;
  col: number;
}

export interface Lead {
  id: string;
  rawId?: number;
  name: string;
  phone: string;
  email: string;
  source: 'Facebook' | 'Instagram' | 'Referido' | 'Feria' | 'Web' | 'WhatsApp';
  interest: string;
  stage: 'Nuevo' | 'Contactado' | 'Visita' | 'Negociación' | 'Convertido' | 'Perdido';
  score: 'Alto' | 'Medio' | 'Bajo';
  advisor: string;
  personaId?: number;
  advisorId?: number | null;
  createdAt: string;
  lastContact: string;
}

export interface Sale {
  statusOriginal?:string;
  observationReason?:string|null;
  groupId?:string;
  groupedLots?:{idReserva:number;codigo:string;lote:string;monto:number;estado:string;fechaVencimiento:string}[];
  id: string;
  code: string;
  type: 'Separación' | 'Venta';
  buyer: string;
  document: string;
  lot: string;
  project: string;
  modality?: 'Contado' | 'Financiado' | 'Crédito bancario';
  amount: number;
  advisor: string;
  date: string;
  dateIso?: string | null;
  contract?: string;
  status: string;
  paymentMethod?: string | null;
  expiresAt?: string | null;
  expiresAtIso?: string | null;
}

export interface Installment {
  id: string;
  saleCode: string;
  buyer: string;
  number: string;
  dueDate: string;
  amount: number;
  paid: number;
  status: PaymentStatus;
}

export interface Voucher {
  id: string;
  code: string;
  buyer: string;
  saleCode: string;
  bank: string;
  amount: number;
  uploadedAt: string;
  status: ReviewStatus;
}

export interface Advisor {
  id: string;
  name: string;
  initials: string;
  type: 'Interno' | 'Externo';
  team: string;
  salesCount: number;
  salesAmount: number;
  commission: number;
  bonus: number;
  discount: number;
  absences: number;
  schedule: string;
  status: ActivityStatus;
}

export interface FinanceEntry {
  id: string;
  concept: string;
  type: 'Ingreso' | 'Egreso';
  category: string;
  project: string;
  date: string;
  amount: number;
  status: PaymentStatus;
}

export interface Receivable {
  id: string;
  buyer: string;
  saleCode: string;
  total: number;
  paid: number;
  overdueDays: number;
  status: PaymentStatus;
}

export interface SystemUser {
  id: string;
  name: string;
  email: string;
  initials: string;
  roles: RoleName[];
  area: string;
  lastAccess: string;
  status: ActivityStatus;
}

export interface AuditEntry {
  id: string;
  user: string;
  role: RoleName;
  action: 'Ver' | 'Crear' | 'Editar' | 'Eliminar' | 'Aprobar' | 'Rechazar' | 'Exportar' | 'Inicio de sesión';
  module: string;
  record: string;
  datetime: string;
  result: 'Éxito' | 'Denegado' | 'Error';
  ip: string;
  device: string;
}

export interface Campaign {
  id: string;
  name: string;
  channel: 'Meta Ads' | 'Google Ads' | 'TikTok' | 'Feria' | 'Email';
  budget: number;
  leads: number;
  cpl: number;
  conversion: number;
  status: ActivityStatus;
}