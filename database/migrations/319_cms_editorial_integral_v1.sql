-- Importación del contenido vigente del sitio, sin registros de demostración.
BEGIN;
DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM public.cms_paginas WHERE codigo='INICIO' AND activo) OR NOT EXISTS (SELECT 1 FROM public.cfg_tipos_seccion WHERE codigo='TEXTO') THEN RAISE EXCEPTION 'Falta INICIO o TEXTO'; END IF; END $$;
INSERT INTO public.cms_secciones(id_pagina,id_tipo_seccion,codigo,titulo,subtitulo,contenido,orden,visible,activo)
SELECT p.id_pagina,t.id_tipo_seccion,v.codigo,v.titulo,v.subtitulo,v.contenido,v.orden,true,true
FROM public.cms_paginas p CROSS JOIN public.cfg_tipos_seccion t CROSS JOIN (VALUES
 ('INICIO_VALOR_1','Proyectos con propósito','','Pensamos en espacios donde las familias puedan construir nuevos recuerdos y hacer realidad sus planes.',10),
 ('INICIO_VALOR_2','Información que genera confianza','','Te orientamos sobre las características del terreno, las condiciones de adquisición y la documentación de tu compra.',11),
 ('INICIO_VALOR_3','Cerca de ti en cada etapa','','Desde tu primera consulta hasta la elección de tu lote, nuestro equipo comercial te acompaña de manera personalizada.',12),
 ('INICIO_VALOR_4','Una experiencia más conectada','','Consulta la disponibilidad de lotes, conoce nuestros proyectos y accede a nuestros canales digitales de atención.',13),
 ('NOSOTROS_PORTADA','Construimos relaciones','basadas en confianza.','MONOLITHE es una empresa inmobiliaria orientada al desarrollo y comercialización de proyectos que buscan ofrecer alternativas de vivienda e inversión.',14),
 ('NOSOTROS_QUIENES','Una propuesta inmobiliaria que busca crecer junto a sus clientes','Quiénes somos','MONOLITHE desarrolla su actividad inmobiliaria con el propósito de brindar información clara, atención cercana y alternativas de adquisición adaptadas a las necesidades de sus clientes.',15),
 ('NOSOTROS_HISTORIA','Una empresa en crecimiento','Nuestra historia','Nuestra historia continúa construyéndose a medida que fortalecemos nuestros proyectos, procesos y relación con los clientes.',16),
 ('NOSOTROS_MISION','Misión','Nuestro propósito','Desarrollar y comercializar alternativas inmobiliarias mediante una atención cercana, información clara y procesos responsables, acompañando a nuestros clientes durante las diferentes etapas de su decisión de compra.',17),
 ('NOSOTROS_VISION','Visión','Hacia dónde vamos','Consolidarnos como una empresa inmobiliaria reconocida por la confianza de sus clientes, la mejora continua de sus procesos y el desarrollo responsable de sus proyectos.',18),
 ('NOSOTROS_VALORES','Principios que orientan nuestra forma de trabajar','Nuestros valores','Estos principios representan la manera en que buscamos relacionarnos con nuestros clientes y desarrollar nuestros procesos.',19),
 ('NOSOTROS_VALOR_1','Transparencia','','Comunicamos de manera clara las condiciones comerciales, características y documentación de nuestros proyectos.',20),
 ('NOSOTROS_VALOR_2','Compromiso','','Trabajamos para brindar una experiencia responsable durante cada etapa del proceso de compra.',21),
 ('NOSOTROS_VALOR_3','Cercanía','','Acompañamos al cliente mediante una atención personalizada y accesible.',22),
 ('NOSOTROS_VALOR_4','Mejora continua','','Buscamos fortalecer nuestros procesos, servicios y herramientas para ofrecer una mejor experiencia a nuestros clientes.',23),
 ('NOSOTROS_HITO_1','Nace MONOLITHE','Origen','MONOLITHE surge con el propósito de desarrollar y comercializar alternativas inmobiliarias orientadas a familias e inversionistas.',24),
 ('NOSOTROS_HITO_2','Condominio Campestre Los Cocos','Proyecto actual','La empresa desarrolla Los Cocos en Picsi. La disponibilidad, las áreas de los lotes y las condiciones comerciales deben confirmarse con un asesor.',25),
 ('NOSOTROS_HITO_3','Fortalecimiento de la gestión','Actualidad','MONOLITHE viene modernizando sus procesos comerciales y de atención para ofrecer mayor trazabilidad e información a sus clientes.',26),
 ('NOSOTROS_HITO_4','Crecimiento responsable','Proyección','La empresa busca consolidar su propuesta inmobiliaria y continuar desarrollando proyectos con procesos cada vez más eficientes.',27),
 ('CONTACTO_PORTADA','Conversemos sobre tu próximo terreno','Contacto','Un asesor podrá ayudarte a conocer nuestros proyectos inmobiliarios.',28),
 ('CONTACTO_CANALES','+51 976 514 477','+51 976 514 477','info@monolithe.com',29),
 ('CONTACTO_OFICINA','Chiclayo, Lambayeque','Lunes a Viernes de 9:00 am a 6:00 pm y sábados de 9:00 am a 1:00 pm','',30),
 ('CONTACTO_SOCIALES','','','',31),
 ('CONTACTO_SOCIALES_2','','','',32),
 ('WEB_IDENTIDAD','MONOLITHE','Inmobiliaria','MONOLITHE S.A.C.',33),
 ('WEB_SEO','MONOLITHE Real Estate Platform','','',34),
 ('WEB_PIE','','Todos los derechos reservados','Desarrollamos condominios campestres y lotes urbanos en Lambayeque, con documentación saneada y financiamiento directo.',35),
 ('WEB_IMAGENES','','','',36),
 ('WEB_FOTOS','','','',37),
 ('CONTACTO_ENLACES','','','',38)
) v(codigo,titulo,subtitulo,contenido,orden)
WHERE p.codigo='INICIO' AND p.activo IS TRUE AND t.codigo='TEXTO'
ON CONFLICT (id_pagina,codigo) DO NOTHING;
CREATE POLICY cms_backend_upd_editorial_v1 ON public.cms_secciones FOR UPDATE TO sigi_cms_user
 USING (codigo IN ('INICIO_VALOR_1','INICIO_VALOR_2','INICIO_VALOR_3','INICIO_VALOR_4','NOSOTROS_PORTADA','NOSOTROS_QUIENES','NOSOTROS_HISTORIA','NOSOTROS_MISION','NOSOTROS_VISION','NOSOTROS_VALORES','NOSOTROS_VALOR_1','NOSOTROS_VALOR_2','NOSOTROS_VALOR_3','NOSOTROS_VALOR_4','NOSOTROS_HITO_1','NOSOTROS_HITO_2','NOSOTROS_HITO_3','NOSOTROS_HITO_4','CONTACTO_PORTADA','CONTACTO_CANALES','CONTACTO_OFICINA','CONTACTO_SOCIALES','CONTACTO_SOCIALES_2','CONTACTO_ENLACES','WEB_IDENTIDAD','WEB_SEO','WEB_PIE','WEB_IMAGENES','WEB_FOTOS') AND activo IS TRUE AND visible IS TRUE AND id_pagina IN (SELECT id_pagina FROM public.cms_paginas WHERE codigo='INICIO' AND activo IS TRUE))
 WITH CHECK (codigo IN ('INICIO_VALOR_1','INICIO_VALOR_2','INICIO_VALOR_3','INICIO_VALOR_4','NOSOTROS_PORTADA','NOSOTROS_QUIENES','NOSOTROS_HISTORIA','NOSOTROS_MISION','NOSOTROS_VISION','NOSOTROS_VALORES','NOSOTROS_VALOR_1','NOSOTROS_VALOR_2','NOSOTROS_VALOR_3','NOSOTROS_VALOR_4','NOSOTROS_HITO_1','NOSOTROS_HITO_2','NOSOTROS_HITO_3','NOSOTROS_HITO_4','CONTACTO_PORTADA','CONTACTO_CANALES','CONTACTO_OFICINA','CONTACTO_SOCIALES','CONTACTO_SOCIALES_2','CONTACTO_ENLACES','WEB_IDENTIDAD','WEB_SEO','WEB_PIE','WEB_IMAGENES','WEB_FOTOS') AND activo IS TRUE AND visible IS TRUE AND id_pagina IN (SELECT id_pagina FROM public.cms_paginas WHERE codigo='INICIO' AND activo IS TRUE));
COMMIT;
