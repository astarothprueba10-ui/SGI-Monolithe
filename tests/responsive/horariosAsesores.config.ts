import { defineConfig } from '@playwright/test';
import base from './playwright.config';
const servers = Array.isArray(base.webServer) ? base.webServer : [];
export default defineConfig({...base,testMatch:'horariosAsesores.spec.ts',projects:base.projects?.filter(p=>['ancho-390','ancho-1365'].includes(p.name??'')),webServer:servers.filter(s=>s.url==='http://127.0.0.1:6181')});
