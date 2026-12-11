DO $$
DECLARE d date:=rrhh_contratos_privado.hoy(); w bigint; w2 bigint; r jsonb;
BEGIN
 INSERT INTO public.seg_permisos(codigo) VALUES('hr.view') ON CONFLICT DO NOTHING;
 INSERT INTO public.seg_roles_permisos SELECT 4,id_permiso FROM public.seg_permisos WHERE codigo='hr.view' ON CONFLICT DO NOTHING;
 INSERT INTO public.cfg_tipos_asesor VALUES(2,'EXTERNO') ON CONFLICT DO NOTHING;
 INSERT INTO public.core_personas VALUES(21,'Reclasificación','Prueba','',true),(22,'Reclasificación','Bloqueada','',true);
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_horario,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso) VALUES(21,'QA-RECLAS',2,1,1,1,d) RETURNING id_trabajador INTO w;
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_horario,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso) VALUES(22,'QA-RECLAS-B',2,1,1,1,d) RETURNING id_trabajador INTO w2;
 INSERT INTO public.com_asesores VALUES(21,21,1,1,d,NULL),(22,22,1,1,d,NULL);
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,motivo,id_usuario_registro) VALUES(w,'INDETERMINADO',d,'Acuerdo sintético',1),(w2,'INDETERMINADO',d,'Acuerdo sintético',1);
 BEGIN PERFORM public.sp_rrhh_reclasificar_externo_v1(1,w,21,d,3,2,true,'Sin autorización de Gerencia'); RAISE EXCEPTION 'FAIL: permiso'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_rrhh_reclasificar_externo_v1(11,w,21,d,3,2,false,'No confirmó documento de servicios'); RAISE EXCEPTION 'FAIL: acuerdo'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO%' THEN RAISE; END IF; END;
 INSERT INTO public.com_ventas_asesores VALUES(220,220,22,100,true);
 INSERT INTO public.ven_contratos VALUES(220,220,d);
 BEGIN PERFORM public.sp_rrhh_reclasificar_externo_v1(11,w2,22,d,3,2,true,'Venta firmada no debe cambiar'); RAISE EXCEPTION 'FAIL: venta histórica'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 r:=public.sp_rrhh_reclasificar_externo_v1(11,w,21,d,3,2,true,'Corrección de registro autorizada');
 IF NOT EXISTS(SELECT 1 FROM public.com_asesores WHERE id_asesor=21 AND id_tipo_asesor=2) OR NOT EXISTS(SELECT 1 FROM public.rrhh_trabajadores WHERE id_trabajador=w AND id_horario IS NULL AND id_tipo_vinculo_laboral=3) OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=w AND esquema='SOLO_COMISION' AND sueldo_mensual=0 AND id_horario IS NULL) OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_externas WHERE id_asesor=21 AND tasa_contado=3 AND tasa_financiada=2) THEN RAISE EXCEPTION 'FAIL: reclasificación atómica'; END IF;
 INSERT INTO public.com_ventas_asesores VALUES(210,210,21,100,true);
 INSERT INTO public.ven_contratos VALUES(210,210,d);
 IF (sgi_asesores_privado.previsualizar(210,false)->>'totalComision')::numeric IS DISTINCT FROM 300::numeric THEN RAISE EXCEPTION 'FAIL: tasa externa'; END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.sp_rrhh_remuneraciones_listar_v1(11)) x WHERE (x->>'idTrabajador')::bigint=w AND x->>'tipoAsesor'='EXTERNO' AND (x->'comisionExterna'->>'contado')::numeric=3) THEN RAISE EXCEPTION 'FAIL: listado externo'; END IF;
 IF has_function_privilege('anon','public.sp_rrhh_reclasificar_externo_v1(bigint,bigint,bigint,date,numeric,numeric,boolean,text)','EXECUTE') THEN RAISE EXCEPTION 'FAIL: acceso público'; END IF;
 RAISE NOTICE 'RRHH 337: identidad, permiso, contrato, bloqueo histórico y comisión externa aprobados';
END $$;
