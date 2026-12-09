import { expect, test } from '@playwright/test';
import { origins, prepareContext } from './fixtures';

test('horario global AM/PM, cálculo, excepciones y payload MFA sin operaciones reales',async({page})=>{
 await prepareContext(page.context(),'backoffice');
 await page.context().addInitScript(()=>{
  const user={idUsuario:1,usuario:'00000001',nombreMostrar:'Gerencia de prueba',iniciales:'GP',requiereCambioPassword:false,autoridades:['ROLE_GERENCIA','dashboard.view','advisors.view','advisors.labor_configure','advisors.commercial_configure']};
  localStorage.setItem('monolithe_user',JSON.stringify(user));
 });
 const asesores=[1,2].map(id=>({id,nombre:'Asesor de prueba '+id,codigo:'ASE-00'+id,condicionDesde:'2020-01-01',idCondicion:id,horario:'Tiempo completo',jornadas:[]}));
 const payloads:unknown[]=[];
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/asistencia'),route=>route.fulfill({json:{asesores,registros:[]}}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/marcaciones/control'),route=>route.fulfill({json:{sedes:[],marcaciones:[]}}));
 await page.route(url=>url.pathname.endsWith('/crm/asesores-fundamentos/mfa/iniciar'),route=>{
  payloads.push(route.request().postDataJSON());
  return route.fulfill({json:{challengeId:'00000000-0000-4000-8000-000000000001',correo:'prueba@example.com',proyectoNombre:'Asesores',expiraEn:300,reenviarEn:60}});
 });
 await page.goto(origins.backoffice+'/asesores?tab=asistencia');
 await page.getByRole('button',{name:'Configurar horario general',exact:true}).click();
 const pick=(label:string,part:string)=>page.getByLabel(label+' '+part,{exact:true});
 await expect(page.getByText('Por completar',{exact:true})).toBeVisible();
 await pick('Hora de entrada','horas').selectOption('8');
 await pick('Hora de entrada','minutos').selectOption('30');
 await pick('Hora de entrada','AM o PM').selectOption('AM');
 await pick('Hora de salida','horas').selectOption('5');
 await pick('Hora de salida','minutos').selectOption('30');
 await pick('Hora de salida','AM o PM').selectOption('AM');
 await expect(page.getByRole('button',{name:'Aplicar a días laborables'})).toBeDisabled();
 await pick('Hora de salida','AM o PM').selectOption('PM');
 await page.getByLabel('Descanso no laborado (min)',{exact:true}).fill('60');
 await page.getByRole('button',{name:'Lunes a sábado',exact:true}).click();
 await expect(page.getByText('48 h 0 min',{exact:true})).toBeVisible();
 await expect(pick('Sábado salida','AM o PM')).toHaveValue('PM');
 await pick('Lunes entrada','horas').selectOption('9');
 await expect(page.getByText('47 h 0 min',{exact:true})).toBeVisible();
 await pick('Hora de entrada','horas').selectOption('7');
 await expect(pick('Lunes entrada','horas')).toHaveValue('9');
 await expect(pick('Martes entrada','horas')).toHaveValue('7');
 await expect(page.getByText('La jornada supera el máximo de 48 horas semanales.',{exact:true})).toBeVisible();
 await pick('Hora de entrada','horas').selectOption('8');
 await page.getByRole('button',{name:'Aplicar a días laborables',exact:true}).click();
 await expect(page.getByText('48 h 0 min',{exact:true})).toBeVisible();
 await page.getByLabel('Divisor diario de sueldo autorizado',{exact:true}).fill('30');
 await page.getByLabel('Motivo / sustento',{exact:true}).fill('Configuración semanal de prueba automatizada');
 await page.getByRole('button',{name:'Aplicar a 2 asesores con MFA',exact:true}).click();
 await expect.poll(()=>payloads.length).toBe(1);
 expect(payloads[0]).toMatchObject({accion:'ASESOR_JORNADA',datos:{idsAsesores:[1,2],minutos:[480,480,480,480,480,480,0],entradas:[510,510,510,510,510,510,-1],salidas:[1050,1050,1050,1050,1050,1050,-1],pausas:[60,60,60,60,60,60,0],divisor:30}});
 await expect(page.getByRole('heading',{name:'Confirmación de seguridad'})).toBeVisible();
});
