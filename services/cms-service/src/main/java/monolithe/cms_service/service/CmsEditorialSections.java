package monolithe.cms_service.service;
import java.net.URI;
import java.util.Map;
import java.util.Set;
final class CmsEditorialSections {
 private static final Set<String> CODES=Set.of("INICIO_SOMOS", "INICIO_VALOR_1", "INICIO_VALOR_2", "INICIO_VALOR_3", "INICIO_VALOR_4", "NOSOTROS_PORTADA", "NOSOTROS_QUIENES", "NOSOTROS_HISTORIA", "NOSOTROS_MISION", "NOSOTROS_VISION", "NOSOTROS_VALORES", "NOSOTROS_VALOR_1", "NOSOTROS_VALOR_2", "NOSOTROS_VALOR_3", "NOSOTROS_VALOR_4", "NOSOTROS_HITO_1", "NOSOTROS_HITO_2", "NOSOTROS_HITO_3", "NOSOTROS_HITO_4", "CONTACTO_PORTADA", "CONTACTO_CANALES", "CONTACTO_OFICINA", "CONTACTO_SOCIALES", "CONTACTO_SOCIALES_2", "CONTACTO_ENLACES", "WEB_IDENTIDAD", "WEB_SEO", "WEB_PIE", "WEB_IMAGENES", "WEB_FOTOS");
 private static final Set<String> OPTIONAL=Set.of("INICIO_VALOR_1", "INICIO_VALOR_2", "INICIO_VALOR_3", "INICIO_VALOR_4", "NOSOTROS_VALOR_1", "NOSOTROS_VALOR_2", "NOSOTROS_VALOR_3", "NOSOTROS_VALOR_4", "CONTACTO_CANALES", "CONTACTO_OFICINA", "CONTACTO_SOCIALES", "CONTACTO_SOCIALES_2", "CONTACTO_ENLACES", "WEB_SEO", "WEB_PIE", "WEB_IMAGENES", "WEB_FOTOS");
 private CmsEditorialSections(){}
 static boolean allows(String code){return code!=null&&CODES.contains(code);}
 static void validate(String code,Map<String,?> fields){
  for(String key:Set.of("titulo","subtitulo","contenido")){
   if(!(fields.get(key) instanceof String text))throw new IllegalArgumentException("Se requieren los tres campos editoriales");
   if((!OPTIONAL.contains(code)||((code.startsWith("INICIO_VALOR_")||code.startsWith("NOSOTROS_VALOR_"))&&!key.equals("subtitulo")))&&text.isBlank())throw new IllegalArgumentException("Completa los textos obligatorios");
  }
  Set<String> urls=switch(code){
   case "CONTACTO_OFICINA" -> Set.of("contenido");
   case "CONTACTO_SOCIALES" -> Set.of("titulo", "subtitulo", "contenido");
   case "CONTACTO_ENLACES" -> Set.of("titulo");
   case "CONTACTO_SOCIALES_2" -> Set.of("titulo", "subtitulo", "contenido");
   case "WEB_SEO" -> Set.of("contenido");
   case "WEB_IMAGENES" -> Set.of("titulo", "subtitulo", "contenido");
   case "WEB_FOTOS" -> Set.of("titulo", "subtitulo", "contenido");
   default -> Set.of();
  };
  for(String key:urls){String value=(String)fields.get(key);if(value.isBlank())continue;URI u=URI.create(value);if(!"https".equalsIgnoreCase(u.getScheme())||u.getHost()==null||u.getUserInfo()!=null)throw new IllegalArgumentException("Usa una URL HTTPS válida");}
  if("CONTACTO_CANALES".equals(code)){
   for(String key:Set.of("titulo","subtitulo")){String phone=(String)fields.get(key);if(!phone.isBlank()&&!phone.matches("[+0-9 ()-]{7,25}"))throw new IllegalArgumentException("Teléfono o WhatsApp inválido");}
   String mail=(String)fields.get("contenido");if(!mail.isBlank()&&!mail.matches("[^\\s@]+@[^\\s@]+\\.[^\\s@]+"))throw new IllegalArgumentException("Correo inválido");
  }
 }
}
