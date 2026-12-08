import {rutaConRetorno} from './lib/portalReturnPath';
import React from 'react';
import { BrowserRouter, Navigate, Route, Routes, useLocation } from 'react-router-dom';
import { PortalLayout } from './components/portal/PortalLayout';
import { PortalFeaturePending } from './components/portal/PortalFeaturePending';
import { Login } from './pages/Login';
import { ForgotPassword } from './pages/ForgotPassword';
import { ResetPassword } from './pages/ResetPassword';
import { Inicio } from './pages/portal/Inicio';
import { MiLote } from './pages/portal/MiLote';
import { Cronograma } from './pages/portal/Cronograma';
import { Pagos } from './pages/portal/Pagos';
import { Documentos } from './pages/portal/Documentos';
import { MiAsesor } from './pages/portal/MiAsesor';
import { Soporte } from './pages/portal/Soporte';
import { NotFound } from './pages/NotFound';
import { ChangePassword } from './pages/ChangePassword';
import { getPortalAuthState } from './lib/portalSession';
import { SessionInactivity } from './components/auth/SessionInactivity';

function rutaInicialPortal() {
  const estado = getPortalAuthState();
  return estado === 'password-change-required'
    ? '/cambiar-contrasena'
    : estado === 'authenticated' ? '/portal' : '/login';
}

function RequireAuth({ children }: { children: React.ReactElement }) {
  const estado = getPortalAuthState();
  const location=useLocation();
  const retorno=location.pathname+location.search;
  if (estado === 'unauthenticated') return <Navigate to={rutaConRetorno('/login',retorno)} replace />;
  if (estado === 'password-change-required') {
    return <Navigate to={rutaConRetorno('/cambiar-contrasena',retorno)} replace />;
  }
  return children;
}

function RequirePasswordChange({ children }: { children: React.ReactElement }) {
  const estado = getPortalAuthState();
  const location=useLocation();
  const retorno=new URLSearchParams(location.search).get('retorno');
  if (estado === 'unauthenticated') return <Navigate to={rutaConRetorno('/login',retorno)} replace />;
  if (estado === 'authenticated') return <Navigate to="/portal" replace />;
  return children;
}

export function App() {
  return (
    <BrowserRouter>
      <SessionInactivity />
      <Routes>
        <Route path="/" element={<Navigate to={rutaInicialPortal()} replace />} />
        <Route path="/login" element={<Login />} />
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
          element={<RequirePasswordChange><ChangePassword /></RequirePasswordChange>}
        />
        <Route
          path="/portal"
          element={
            <RequireAuth>
              <PortalLayout />
            </RequireAuth>
          }
        >
          <Route index element={<Inicio />} />
          <Route path="lote" element={<MiLote />} />
          <Route path="cronograma" element={<Cronograma />} />
          <Route path="pagos" element={<Pagos />} />
          <Route path="documentos" element={<Documentos />} />
          <Route path="asesor" element={<MiAsesor />} />
          <Route path="soporte" element={<Soporte />} />
          <Route path="perfil" element={<PortalFeaturePending titulo="Mi perfil" />} />
        </Route>
        <Route path="*" element={<NotFound />} />
      </Routes>
    </BrowserRouter>
  );
}
