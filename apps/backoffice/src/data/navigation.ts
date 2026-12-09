import {
  BuildingIcon,
  ClipboardListIcon,
  CreditCardIcon,
  LayoutDashboardIcon,
  MapIcon,
  MegaphoneIcon,
  PanelsTopLeftIcon,
  ScrollTextIcon,
  ShieldCheckIcon,
  UsersIcon,
  ClockIcon,
  QrCodeIcon,
  UserSquareIcon,
  WalletIcon } from
'lucide-react';
import type { LucideIcon } from 'lucide-react';
import type { ModuleKey, Permission, RoleName } from '../types';

export interface NavItem {
  label: string;
  to: string;
  icon: LucideIcon;
  module: ModuleKey;
  permission: Permission;
  anyPermissions?: readonly Permission[];
  allowedRoles?: readonly RoleName[];
}

export interface NavGroup {
  label: string;
  items: NavItem[];
}

export const NAV_GROUPS: NavGroup[] = [
{
  label: 'General',
  items: [
  {
    label: 'Dashboard',
    to: '/',
    icon: LayoutDashboardIcon,
    module: 'dashboard',
    permission: 'dashboard.view'
  }]

},
{
  label: 'Comercial',
  items: [
  {
    label: 'Proyectos y lotes',
    to: '/proyectos',
    icon: BuildingIcon,
    module: 'projects',
    permission: 'projects.view'
  },
  {
    label: 'Plano interactivo',
    to: '/plano',
    icon: MapIcon,
    module: 'lots',
    permission: 'lots.view'
  },
  {
    label: 'CRM y clientes',
    to: '/crm',
    icon: UserSquareIcon,
    module: 'crm',
    permission: 'crm.view'
  },
  {
    label: 'Separaciones y ventas',
    to: '/ventas',
    icon: ClipboardListIcon,
    module: 'sales',
    permission: 'sales.view'
  },
  {
    label: 'Anulaciones',
    to: '/anulaciones',
    icon: ScrollTextIcon,
    module: 'annulments',
    permission: 'annulments.view'
  },
  {
    label: 'Marketing',
    to: '/marketing',
    icon: MegaphoneIcon,
    module: 'marketing',
    permission: 'marketing.view'
  },
  {
    label: 'Editar página web',
    to: '/contenido-web',
    icon: PanelsTopLeftIcon,
    module: 'web_content',
    permission: 'web_content.view'
  }]

},
{
  label: 'Finanzas',
  items: [
  {
    label: 'Financiamiento y pagos',
    to: '/financiamiento',
    icon: CreditCardIcon,
    module: 'financing',
    permission: 'financing.view'
  },
  {
    label: 'Finanzas',
    to: '/finanzas',
    icon: WalletIcon,
    module: 'finance',
    permission: 'finance.view'
  }]

},
{
  label: 'Personas',
  items: [
  {
    label: 'Marcar asistencia', to: '/mi-asistencia', icon: ClockIcon, module: 'advisors', permission: 'advisors.attendance_self', allowedRoles: ['Asesor']
  },
  {
    label: 'Control de asistencia', to: '/control-asistencia', icon: QrCodeIcon, module: 'advisors', permission: 'advisors.labor_configure'
  },
  {
    label: 'Asesores',
    to: '/asesores',
    icon: UsersIcon,
    module: 'advisors',
    permission: 'advisors.view'
  },
  {
    label: 'Trabajadores',
    to: '/trabajadores',
    icon: UserSquareIcon,
    module: 'hr',
    permission: 'hr.view'
  }]

},
{
  label: 'Administración',
  items: [
  {label:'Mesa de ayuda',to:'/mesa-ayuda',icon:ClipboardListIcon,module:'crm',permission:'crm.view',allowedRoles:['Administrador','Gerencia']},
  {
    label: 'Usuarios y roles',
    to: '/usuarios',
    icon: ShieldCheckIcon,
    module: 'users',
    permission: 'users.view',
    allowedRoles: ['Administrador', 'Gerencia', 'RRHH']
  },
  {
    label: 'Auditoría',
    to: '/auditoria',
    icon: ScrollTextIcon,
    module: 'audit',
    permission: 'audit.view'
  }]

}];


export const ALL_NAV_ITEMS: NavItem[] = NAV_GROUPS.flatMap((g) => g.items);
