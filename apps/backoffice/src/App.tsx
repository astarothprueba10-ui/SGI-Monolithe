import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom';
import { ToastHost } from './components/ui/ToastHost';
import { AuthProvider } from './contexts/AuthContext';
import { AppShell } from './components/layout/AppShell';
import { AccountAdminPermissionRoute, PermissionRoute } from './components/auth/PermissionRoute';
import { SessionInactivity } from './components/auth/SessionInactivity';
import { Dashboard } from './pages/Dashboard';
import { Projects } from './pages/Projects';
import { ProjectDetail } from './pages/ProjectDetail';
import { LotMap } from './pages/LotMap';
import { Crm } from './pages/Crm';
import { Marketing } from './pages/Marketing';
import { WebContent } from './pages/WebContent';
import { Sales } from './pages/Sales';
import { Anulaciones } from './pages/Anulaciones';
import { Financing } from './pages/Financing';
import { Finance } from './pages/Finance';
import { MiAsistencia } from './pages/MiAsistencia';
import { ControlAsistencia } from './pages/ControlAsistencia';
import { Advisors } from './pages/Advisors';
import { MesaAyuda } from './pages/MesaAyuda';
import { Workers } from './pages/Workers';
import { UsersAndRoles } from './pages/UsersAndRoles';
import { Audit } from './pages/Audit';
import { Unauthorized } from './pages/Unauthorized';
import { NotFound } from './pages/NotFound';
import { Component, type ErrorInfo, type ReactElement } from 'react';
import { CommercialMfaModal } from './components/projects/CommercialMfaModal';
import { Login } from './pages/Login';
import { ChangePassword } from './pages/ChangePassword';
import { ResetPassword } from './pages/ResetPassword';
import { ForgotPassword } from './pages/ForgotPassword';
import { ConfirmarCorreo } from './pages/ConfirmarCorreo';
import {
  getSessionRoles,
  getStoredAuthUser
} from './lib/authSession';

console.log('ENV CHECK:', {
  auth: import.meta.env.VITE_AUTH_API_URL,
  cms: import.meta.env.VITE_CMS_API_URL,
  core: import.meta.env.VITE_CORE_API_URL
});

function RequireBackofficeAuth({
  children
}: {
  children: ReactElement;
}) {
  const authUser = getStoredAuthUser();

  if (!authUser || getSessionRoles(authUser.autoridades).length === 0) {
    return <Navigate to="/login" replace />;
  }

  if (authUser.requiereCambioPassword) {
    return <Navigate to="/cambiar-contrasena" replace />;
  }

  return children;
}

function RequirePasswordChange({
  children
}: {
  children: ReactElement;
}) {
  const authUser = getStoredAuthUser();

  if (!authUser || getSessionRoles(authUser.autoridades).length === 0) {
    return <Navigate to="/login" replace />;
  }

  if (!authUser.requiereCambioPassword) {
    return <Navigate to="/" replace />;
  }

  return children;
}

// Aísla fallos del visor sin desmontar la navegación del backoffice.
class LotMapErrorBoundary extends Component<{children:ReactElement},{failed:boolean}> {
  state={failed:false};
  static getDerivedStateFromError(){return {failed:true};}
  componentDidCatch(error:Error,info:ErrorInfo){
    console.error('[Plano] Error de renderizado',error,info.componentStack);
  }
  render(){
    if(!this.state.failed)return this.props.children;
    return <section role="alert" className="rounded-xl border border-brand-200 bg-white p-6">
      <h1 className="text-lg font-semibold text-brand-900">No se pudo mostrar el plano interactivo</h1>
      <p className="mt-2 text-sm text-brand-600">La vista encontró un error. Puedes volver a intentar sin salir del aplicativo.</p>
      <button type="button" className="mt-4 rounded-md bg-brand-900 px-4 py-2 text-sm font-semibold text-white"
        onClick={()=>this.setState({failed:false})}>Reintentar plano</button>
    </section>;
  }
}

export function App({
  sidebarCollapsed = false
}: {
  sidebarCollapsed?: boolean;
}) {
  return (
    <AuthProvider>
      <SessionInactivity />
      <BrowserRouter>
        <Routes>
          {/* RUTAS PÚBLICAS */}
          <Route path="/login" element={<Login />} />

          <Route
            path="/confirmar-correo"
            element={<ConfirmarCorreo />}
          />

          <Route
            path="/recuperar-contrasena"
            element={<ForgotPassword />}
          />

          <Route
            path="/restablecer-contrasena"
            element={<ResetPassword />}
          />

          <Route
            path="/cambiar-contrasena"
            element={
              <RequirePasswordChange>
                <ChangePassword />
              </RequirePasswordChange>
            }
          />

          {/* RUTAS PROTEGIDAS */}
          <Route
            element={
              <RequireBackofficeAuth>
                <AppShell initialCollapsed={sidebarCollapsed} />
              </RequireBackofficeAuth>
            }
          >
            <Route
              index
              element={
                <PermissionRoute permission="dashboard.view">
                  <Dashboard />
                </PermissionRoute>
              }
            />

            <Route
              path="/proyectos"
              element={
                <PermissionRoute permission="projects.view">
                  <Projects />
                </PermissionRoute>
              }
            />

            <Route
              path="/proyectos/:idProyecto"
              element={
                <PermissionRoute permission="projects.view">
                  <ProjectDetail />
                </PermissionRoute>
              }
            />

            <Route
              path="/plano"
              element={
                <PermissionRoute permission="lots.view">
                  <LotMapErrorBoundary><LotMap /></LotMapErrorBoundary>
                </PermissionRoute>
              }
            />

            <Route
              path="/crm"
              element={
                <PermissionRoute permission="crm.view">
                  <Crm />
                </PermissionRoute>
              }
            />

            <Route
              path="/marketing"
              element={
                <PermissionRoute permission="marketing.view">
                  <Marketing />
                </PermissionRoute>
              }
            />

            <Route
              path="/contenido-web"
              element={
                <PermissionRoute permission="web_content.view">
                  <WebContent />
                </PermissionRoute>
              }
            />

            <Route
              path="/ventas"
              element={
                <PermissionRoute permission="sales.view">
                  <Sales />
                </PermissionRoute>
              }
            />

            <Route path="/anulaciones" element={
              <PermissionRoute permission="annulments.view">
                <Anulaciones />
              </PermissionRoute>
            } />

            <Route
              path="/financiamiento"
              element={
                <PermissionRoute permission="financing.view">
                  <Financing />
                </PermissionRoute>
              }
            />

            <Route
              path="/finanzas"
              element={
                <PermissionRoute permission="finance.view">
                  <Finance />
                </PermissionRoute>
              }
            />

            <Route
              path="/asesores"
              element={
                <PermissionRoute permission="advisors.view">
                  <Advisors />
                </PermissionRoute>
              }
            />

            <Route
              path="/trabajadores"
              element={
                <PermissionRoute permission="hr.view">
                  <Workers />
                </PermissionRoute>
              }
            />

            <Route
              path="/usuarios"
              element={
                <AccountAdminPermissionRoute permission="users.view">
                  <UsersAndRoles />
                </AccountAdminPermissionRoute>
              }
            />

            <Route
              path="/auditoria"
              element={
                <PermissionRoute permission="audit.view">
                  <Audit />
                </PermissionRoute>
              }
            />

            <Route path="/control-asistencia" element={<PermissionRoute permission="advisors.labor_configure"><ControlAsistencia /></PermissionRoute>} />
            <Route path="/mi-asistencia" element={<PermissionRoute permission="advisors.attendance_self"><MiAsistencia /></PermissionRoute>} />
            <Route path="/mesa-ayuda" element={<PermissionRoute permission="crm.view"><MesaAyuda /></PermissionRoute>} />

            <Route path="/no-autorizado" element={<Unauthorized />} />

            <Route path="*" element={<NotFound />} />
          </Route>
        </Routes>

        <CommercialMfaModal />
        <ToastHost />
      </BrowserRouter>
    </AuthProvider>
  );
}
