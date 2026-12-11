package monolithe.auth_service.service;

import jakarta.mail.MessagingException;
import jakarta.mail.internet.MimeMessage;
import java.net.URI;
import java.time.OffsetDateTime;
import java.time.format.DateTimeFormatter;
import java.util.Locale;
import java.util.Set;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import monolithe.auth_service.dto.CredentialMailContext;
import monolithe.auth_service.dto.MfaPortal;
import monolithe.auth_service.exception.CredentialMailException;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.mail.MailException;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.mail.javamail.MimeMessageHelper;
import org.springframework.stereotype.Service;
import org.springframework.web.util.HtmlUtils;

@Slf4j
@Service
@RequiredArgsConstructor
public class EmailService {

  private final JavaMailSender mailSender;

  @Value("${security.mail.from}")
  private String remitente;

  @Value("${security.portal.administrativo-url}")
  private String portalAdministrativoUrl;

  @Value("${security.portal.cliente-url}")
  private String portalClienteUrl;

  /** Avisos de cobros: recibido no equivale a acreditado. No adjunta evidencia ni datos bancarios. */
  public void enviarAvisoPagoPortal(monolithe.auth_service.repository.PortalPaymentMailRepository.Aviso a) {
    try {
      String base=portalClienteUrl.strip().replaceAll("/+$","");
      URI uri=URI.create(base);
      boolean local="http".equalsIgnoreCase(uri.getScheme())&&("localhost".equalsIgnoreCase(uri.getHost())||"127.0.0.1".equals(uri.getHost()));
      if(uri.getHost()==null||uri.getUserInfo()!=null||uri.getQuery()!=null||uri.getFragment()!=null||(!"https".equalsIgnoreCase(uri.getScheme())&&!local))
          throw new IllegalStateException("URL de portal no válida.");
      String enlace=base+"/portal/pagos";
      boolean confirmado="CONFIRMADO".equals(a.evento()), rechazado="RECHAZADO".equals(a.evento()), observado="OBSERVADO".equals(a.evento());
      if(!confirmado&&!rechazado&&!observado&&!"RECIBIDO".equals(a.evento())) throw new IllegalArgumentException("Evento desconocido.");
      String titulo=confirmado?"¡Tu pago fue confirmado!":rechazado?"Tu comprobante fue rechazado":observado?"Tu comprobante necesita una corrección":"¡Recibimos tu comprobante!";
      String estado=confirmado?"Pago confirmado":rechazado?"Rechazado":observado?"Observado":"En revisión";
      String descripcion=confirmado?"Finanzas verificó y confirmó tu pago. Consulta el historial de tu compra para revisar el estado actualizado.":rechazado?"Finanzas revisó tu comprobante y no pudo validarlo. Si ya transferiste, no realices otra transferencia: revisa el motivo.":observado?"Finanzas requiere una corrección de tu comprobante. Si ya transferiste el dinero, no vuelvas a pagar; presenta la evidencia corregida desde tu Portal Cliente.":"Tu comprobante fue registrado. Nuestro equipo de Finanzas verificará el ingreso; el saldo aún no se ha reducido. Te avisaremos cuando finalice la revisión.";
      String nombre=a.nombre()==null||a.nombre().isBlank()?"Cliente":a.nombre();
      java.text.NumberFormat nf=java.text.NumberFormat.getCurrencyInstance(Locale.forLanguageTag("es-PE"));
      nf.setCurrency(java.util.Currency.getInstance(a.moneda()));
      String monto=nf.format(a.monto());
      String fecha=a.fechaOperacion().format(DateTimeFormatter.ofPattern("dd/MM/yyyy"));
      String evento=a.fechaEvento().atZoneSameInstant(java.time.ZoneId.of("America/Lima")).format(DateTimeFormatter.ofPattern("dd/MM/yyyy HH:mm"));
      String observacion=(rechazado||observado)&&a.motivo()!=null?a.motivo():"";
      String texto="Hola, "+nombre+". "+titulo+"\n"+descripcion+"\n\nReferencia: "+a.referencia()+"\nCódigo de operación: "+a.codigoPago()
        +"\nProyecto: "+a.proyecto()+"\nLote: "+a.lote()+"\nConcepto: "+a.concepto()+"\nImporte: "+monto+"\nFecha de operación: "+fecha
        +"\nEstado: "+estado+"\nFecha de actualización: "+evento+(observacion.isEmpty()?"":"\nMotivo: "+observacion)+"\n\nConsulta tus pagos: "+enlace+"\nMONOLITHE";
      String color=confirmado?"#18784c":rechazado?"#9f1239":"#9a6b16";
      String avance=confirmado?"&#10003; Registro &nbsp; &rarr; &nbsp; &#10003; Revisión &nbsp; &rarr; &nbsp; &#10003; Confirmado":rechazado?"&#10003; Registro &nbsp; &rarr; &nbsp; Revisión finalizada &nbsp; &rarr; &nbsp; Rechazado":observado?"&#10003; Registro &nbsp; &rarr; &nbsp; Observado &nbsp; &rarr; &nbsp; Subsanar":"&#10003; Registro &nbsp; &rarr; &nbsp; En revisión &nbsp; &rarr; &nbsp; Confirmación";
      String html="""
        <!doctype html><html lang="es"><body style="margin:0;background:#f2f5f8;color:#142b43;font-family:Arial,sans-serif">
        <table role="presentation" width="100%%" cellspacing="0" cellpadding="0"><tr><td align="center" style="padding:24px 12px">
        <table role="presentation" width="100%%" cellspacing="0" cellpadding="0" style="max-width:600px;background:white;border:1px solid #dbe4ee;border-radius:16px;overflow:hidden">
        <tr><td style="padding:28px;background:#142b43;border-bottom:4px solid #c9a85f;color:white">
        <strong style="font-size:22px;letter-spacing:2px;color:#e4c783">MONOLITHE</strong><p style="margin:6px 0 0;font-size:12px">Tu inversión, paso a paso</p><h1 style="margin:20px 0 0;font-size:26px;line-height:1.25">%s</h1></td></tr>
        <tr><td style="padding:28px"><h2 style="font-size:19px;margin:0 0 12px">Hola, %s</h2><p style="font-size:14px;line-height:1.7">%s</p>
        <div style="padding:16px;background:#f7f4ec;border-radius:10px;text-align:center;margin:22px 0"><span style="font-size:12px;font-weight:bold;color:%s">%s</span><p style="margin:9px 0 0;font-size:26px;font-weight:bold">%s</p></div>
        <div style="padding:12px;text-align:center;background:#f2f5f8;color:#142b43;font-size:12px;border-radius:8px">%s</div>
        <table role="presentation" width="100%%" cellpadding="8" cellspacing="0" style="font-size:13px;line-height:1.5;margin-top:20px">
        <tr><td style="color:#64748b">Compra / reserva</td><td><strong>%s</strong></td></tr>
        <tr><td style="color:#64748b">Código de operación</td><td>%s</td></tr>
        <tr><td style="color:#64748b">Proyecto</td><td>%s</td></tr><tr><td style="color:#64748b">Lote</td><td>%s</td></tr>
        <tr><td style="color:#64748b">Concepto</td><td>%s</td></tr><tr><td style="color:#64748b">Fecha de operación</td><td>%s</td></tr>
        <tr><td style="color:#64748b">Actualización (Perú)</td><td>%s</td></tr></table>
        %s
        <p style="text-align:center;margin:26px 0"><a href="%s" style="display:inline-block;padding:14px 28px;background:#142b43;color:white;border-radius:8px;text-decoration:none;font-weight:bold">Ver historial de pagos</a></p>
        <p style="font-size:12px;color:#475569;line-height:1.6">Gracias por confiar en Monolithe. Si ya enviaste un comprobante, no dupliques tu pago.</p></td></tr>
        <tr><td style="background:#f8fafc;padding:18px;text-align:center;font-size:11px;color:#64748b">Notificación automática · MONOLITHE<br>Nunca solicitamos contraseñas ni códigos de seguridad por correo.</td></tr>
        </table></td></tr></table></body></html>
        """.formatted(HtmlUtils.htmlEscape(titulo),HtmlUtils.htmlEscape(nombre),HtmlUtils.htmlEscape(descripcion),color,HtmlUtils.htmlEscape(estado),HtmlUtils.htmlEscape(monto),avance,
          HtmlUtils.htmlEscape(a.referencia()),HtmlUtils.htmlEscape(a.codigoPago()),HtmlUtils.htmlEscape(a.proyecto()),HtmlUtils.htmlEscape(a.lote()),HtmlUtils.htmlEscape(a.concepto()),HtmlUtils.htmlEscape(fecha),HtmlUtils.htmlEscape(evento),
          observacion.isEmpty()?"":"<p style=\"padding:12px;background:#fff5f6;color:#9f1239;border-radius:8px\"><strong>Motivo:</strong> "+HtmlUtils.htmlEscape(observacion)+"</p>",HtmlUtils.htmlEscape(enlace));
      MimeMessage mensaje=mailSender.createMimeMessage();
      MimeMessageHelper helper=new MimeMessageHelper(mensaje,true,"UTF-8");
      helper.setFrom(remitente);
      helper.setTo(monolithe.auth_service.validation.EmailAddressPolicy.normalizeRequired(a.destinatario()));
      helper.setSubject(titulo+" | MONOLITHE");
      helper.setText(texto,html);
      mailSender.send(mensaje);
    }catch(MessagingException e){throw new MailException("No se pudo preparar el aviso de pago.",e){};}
  }

  /** Aviso financiero transaccional; no incluye archivos ni tokens de acceso. */
  public void enviarRechazoComprobantePortal(monolithe.auth_service.repository.PortalRejectionMailRepository.Aviso a) {
    try {
      String base=portalClienteUrl.strip().replaceAll("/+$","");
      URI uri=URI.create(base);
      boolean local="http".equalsIgnoreCase(uri.getScheme())&&("localhost".equalsIgnoreCase(uri.getHost())||"127.0.0.1".equals(uri.getHost()));
      if(uri.getHost()==null||uri.getUserInfo()!=null||uri.getQuery()!=null||uri.getFragment()!=null||(!"https".equalsIgnoreCase(uri.getScheme())&&!local))
          throw new IllegalStateException("URL de portal no válida.");
      String ruta=a.ruta()!=null&&a.ruta().matches("/portal/pagos[?]reintento=[0-9]+")?a.ruta():"/portal/pagos";
      String enlace=base+ruta;
      java.text.NumberFormat nf=java.text.NumberFormat.getCurrencyInstance(Locale.forLanguageTag("es-PE"));
      nf.setCurrency(java.util.Currency.getInstance(a.moneda()));
      String monto=nf.format(a.monto());
      String fecha=a.fechaOperacion().format(DateTimeFormatter.ofPattern("dd/MM/yyyy"));
      String nombre=a.nombre()==null||a.nombre().isBlank()?"Cliente":a.nombre();
      String texto="Hola, "+nombre+". Tu comprobante de pago fue rechazado.\n\nMotivo: "+a.motivo()
        +"\nCompra: "+a.codigoVenta()+"\nProyecto: "+a.proyecto()+"\nLote: "+a.lote()+"\nConcepto: "+a.concepto()
        +"\nImporte presentado: "+monto+"\nFecha reportada: "+fecha
        +"\n\nRegistra nuevamente el comprobante: "+enlace
        +"\nSi ya transferiste el dinero, no realices otra transferencia. Corrige la evidencia. El saldo solo disminuye al confirmar y aplicar el pago.\nMONOLITHE";
      String html="""
        <!doctype html><html lang="es"><body style="margin:0;background:#f2f5f8;color:#142b43;font-family:Arial,sans-serif">
        <table role="presentation" width="100%%" cellspacing="0" cellpadding="0"><tr><td align="center" style="padding:24px 12px">
        <table role="presentation" width="100%%" cellspacing="0" cellpadding="0" style="max-width:580px;background:#fff;border:1px solid #dbe4ee;border-radius:14px;overflow:hidden">
        <tr><td style="padding:24px 28px;border-bottom:4px solid #4cbb17;background:#142b43;color:white"><strong style="font-size:22px;letter-spacing:1px">MONOLITHE</strong><br><span style="font-size:12px;color:#c7d6e5">Portal del cliente · Gestión de pagos</span></td></tr>
        <tr><td style="padding:28px"><span style="font-size:11px;font-weight:bold;color:#b45309;letter-spacing:1px">ACCIÓN REQUERIDA</span>
        <h1 style="font-size:24px;line-height:1.25;margin:12px 0">Tu comprobante de pago fue rechazado</h1>
        <p style="font-size:14px;line-height:1.7">Hola, <strong>%s</strong>. Hemos revisado tu comprobante. Por favor, verifica la observación y presenta la información correcta desde tu cuenta.</p>
        <div style="border:1px solid #f4d6db;border-left:4px solid #be123c;background:#fff5f6;border-radius:8px;padding:16px;margin:20px 0"><strong style="font-size:13px;color:#9f1239">Motivo del rechazo</strong><p style="font-size:14px;line-height:1.6;margin:8px 0 0;overflow-wrap:anywhere">%s</p></div>
        <table role="presentation" width="100%%" cellpadding="8" cellspacing="0" style="font-size:13px;line-height:1.5;background:#f8fafc;border:1px solid #e2e8f0;border-radius:8px">
        <tr><td style="color:#64748b">Compra</td><td><strong>%s</strong></td></tr>
        <tr><td style="color:#64748b">Proyecto / lote</td><td>%s · %s</td></tr>
        <tr><td style="color:#64748b">Concepto</td><td>%s</td></tr>
        <tr><td style="color:#64748b">Importe presentado</td><td><strong>%s</strong></td></tr>
        <tr><td style="color:#64748b">Fecha reportada</td><td>%s</td></tr></table>
        <p style="font-size:14px;line-height:1.7;margin:24px 0 18px">Ingresa al portal con tu cuenta y registra nuevamente el comprobante.</p>
        <table role="presentation" cellspacing="0" cellpadding="0"><tr><td bgcolor="#142b43" style="border-radius:8px"><a href="%s" style="display:inline-block;padding:14px 20px;color:#fff;font-weight:bold;font-size:14px;text-decoration:none">Registrar nuevo comprobante</a></td></tr></table>
        <p style="font-size:12px;line-height:1.7;color:#475569;margin:24px 0 0;border-top:1px solid #e2e8f0;padding-top:16px"><strong>Importante:</strong> si ya enviaste el dinero, no realices otra transferencia. Corrige los datos o la evidencia. El saldo solo disminuye al confirmar y aplicar el pago.</p></td></tr>
        <tr><td style="padding:18px 24px;background:#f8fafc;text-align:center;color:#64748b;font-size:11px;line-height:1.6">Notificación automática de MONOLITHE<br>Nunca solicitamos contraseñas ni códigos de seguridad por correo.</td></tr>
        </table></td></tr></table></body></html>
        """.formatted(HtmlUtils.htmlEscape(nombre),HtmlUtils.htmlEscape(a.motivo()),HtmlUtils.htmlEscape(a.codigoVenta()),
          HtmlUtils.htmlEscape(a.proyecto()),HtmlUtils.htmlEscape(a.lote()),HtmlUtils.htmlEscape(a.concepto()),HtmlUtils.htmlEscape(monto),HtmlUtils.htmlEscape(fecha),HtmlUtils.htmlEscape(enlace));
      MimeMessage mensaje=mailSender.createMimeMessage();
      MimeMessageHelper helper=new MimeMessageHelper(mensaje,true,"UTF-8");
      helper.setFrom(remitente);
      helper.setTo(monolithe.auth_service.validation.EmailAddressPolicy.normalizeRequired(a.destinatario()));
      helper.setSubject("Tu comprobante de pago fue rechazado | MONOLITHE");
      helper.setText(texto,html);
      mailSender.send(mensaje);
    }catch(MessagingException e){throw new MailException("No se pudo preparar el aviso de rechazo.",e){};}
  }

  /**
   * Invitación de primera vinculación, enviada al correo principal verificado.
   * No contiene contraseña, semilla TOTP, URL con credenciales ni códigos de recuperación.
   */
  public void enviarInvitacionMfa(String destinatario, String codigo) {
    enviarCodigoSeguridad(destinatario, codigo,
        "Activa la verificación en dos pasos - MONOLITHE",
        "Activa tu autenticador", "CÓDIGO DE ACTIVACIÓN",
        "Usa este código después de introducir tu documento y contraseña. Luego vincula tu aplicación autenticadora.",
        "Válido durante 24 horas. No compartas el código con nadie.");
  }

  /** Copia del código nuevo, exclusivamente tras confirmar la vinculación TOTP. */
  public void enviarCodigoRespaldoMfa(String destinatario, String codigo) {
    enviarCodigoSeguridad(destinatario, codigo,
        "Tu código de recuperación MFA - MONOLITHE",
        "Guarda tu código de recuperación", "CÓDIGO DE RECUPERACIÓN",
        "Tu autenticador ha sido vinculado. Guarda este código en un gestor de contraseñas o en un lugar seguro. Sirve para vincular otro autenticador después de comprobar tu contraseña.",
        "Es de un solo uso. No es el código de seis dígitos del autenticador. No lo compartas; protege tu correo y elimina este mensaje después de guardarlo.");
  }

  private void enviarCodigoSeguridad(String destinatario, String codigo, String asunto,
                                     String titulo, String etiqueta, String instrucciones, String aviso) {
    try {
      MimeMessage mensaje = mailSender.createMimeMessage();
      MimeMessageHelper helper = new MimeMessageHelper(mensaje, true, "UTF-8");
      helper.setFrom(remitente);
      helper.setTo(monolithe.auth_service.validation.EmailAddressPolicy.normalizeRequired(destinatario));
      helper.setSubject(asunto);
      String texto = "MONOLITHE - " + titulo + "\n\n" + instrucciones + "\n\n"
          + etiqueta + ": " + codigo + "\n\n" + aviso
          + "\nSi no reconoces esta operación, contacta con Administración. Nunca pediremos tu contraseña por correo.";
      String html = """
          <!doctype html><html lang="es"><body style="margin:0;padding:0;background:#f1f5f9;font-family:Arial,sans-serif;color:#20354c">
          <table role="presentation" width="100%%" cellpadding="0" cellspacing="0" style="background:#f1f5f9"><tr><td align="center" style="padding:28px 12px">
          <table role="presentation" width="100%%" cellpadding="0" cellspacing="0" style="max-width:600px;background:#ffffff;border:1px solid #dce5ee;border-radius:16px;overflow:hidden">
          <tr><td style="background:#142b45;color:#ffffff;padding:25px 30px"><strong style="font-size:24px;letter-spacing:1px">MONOLITHE</strong><div style="margin-top:8px;color:#a9e3df;font-size:13px">CENTRO DE SEGURIDAD · SIGI</div></td></tr>
          <tr><td style="padding:28px 30px">
          <span style="display:inline-block;background:#e7f8f2;color:#11634d;border-radius:6px;padding:7px 12px;font-size:12px;font-weight:bold">VERIFICACIÓN EN DOS PASOS</span>
          <h1 style="font-size:25px;line-height:1.3;margin:20px 0 12px;color:#142b45">%s</h1>
          <p style="font-size:15px;line-height:1.65;color:#475569">%s</p>
          <div style="margin:24px 0;background:#edf6ff;border:1px solid #c9ddf5;border-radius:12px;padding:20px;text-align:center">
          <div style="font-size:12px;letter-spacing:1px;font-weight:bold;color:#245487">%s</div>
          <div style="font-family:Consolas,monospace;font-size:18px;font-weight:bold;line-height:1.5;word-break:break-all;margin:12px 0;color:#173a64">%s</div>
          <div style="font-size:12px;color:#526880">Selecciona el código y cópialo en la pantalla de Monolithe.</div></div>
          <p style="background:#fff6e5;border-left:4px solid #d99b26;border-radius:6px;padding:14px;font-size:13px;line-height:1.6;color:#714b12">%s</p>
          <p style="font-size:13px;line-height:1.6;color:#64748b">Si no reconoces esta operación, contacta con Administración. Nunca pediremos tu contraseña por correo.</p>
          </td></tr><tr><td align="center" style="background:#f8fafc;padding:18px;font-size:12px;color:#64748b">MONOLITHE · Sistema Integrado de Gestión · Mensaje de seguridad</td></tr></table>
          </td></tr></table></body></html>
          """.formatted(HtmlUtils.htmlEscape(titulo), HtmlUtils.htmlEscape(instrucciones),
              HtmlUtils.htmlEscape(etiqueta), HtmlUtils.htmlEscape(codigo), HtmlUtils.htmlEscape(aviso));
      helper.setText(texto, html);
      mailSender.send(mensaje);
    } catch (MessagingException e) {
      throw new MailException("No se pudo preparar el correo de seguridad MFA.", e) {};
    }
  }

  /** Notifica un acceso confirmado desde un navegador nuevo para la cuenta. */
  public void enviarAvisoNuevoDispositivo(String destinatario, MfaPortal portal, OffsetDateTime hora) {
    try {
      MimeMessage mensaje = mailSender.createMimeMessage();
      MimeMessageHelper helper = new MimeMessageHelper(mensaje, false, "UTF-8");
      helper.setFrom(remitente);
      helper.setTo(monolithe.auth_service.validation.EmailAddressPolicy.normalizeRequired(destinatario));
      helper.setSubject("Inicio de sesión en un dispositivo nuevo - MONOLITHE");
      String sitio = portal == MfaPortal.CLIENTE ? "Portal Cliente" : "Backoffice";
      String fecha = hora.format(DateTimeFormatter.ofPattern("dd/MM/yyyy HH:mm"));
      helper.setText("Iniciaste sesión en Monolithe desde un dispositivo diferente.\n\n"
          + "Portal: " + sitio + "\nFecha y hora de Perú: " + fecha + "\n\n"
          + "Si no reconoces este acceso, cambia tu contraseña y comunícate con soporte.", false);
      mailSender.send(mensaje);
    } catch (MessagingException e) {
      throw new MailException("No se pudo preparar la alerta de inicio de sesión.", e) {};
    }
  }

  /** Alerta al propietario por un restablecimiento administrativo de su autenticador. */
  public void enviarAvisoRestablecimientoMfa(String destinatario) {
    try {
      MimeMessage mensaje = mailSender.createMimeMessage();
      MimeMessageHelper helper = new MimeMessageHelper(mensaje, false, "UTF-8");
      helper.setFrom(remitente);
      helper.setTo(monolithe.auth_service.validation.EmailAddressPolicy.normalizeRequired(destinatario));
      helper.setSubject("Alerta: autenticador restablecido - MONOLITHE");
      helper.setText("MONOLITHE: un administrador autorizó el restablecimiento "
        + "de tu autenticador de inicio de sesión tras verificar tu identidad. "
        + "Las sesiones anteriores han sido revocadas. Para acceder, inicia sesión "
        + "con tu documento y contraseña y solicita una nueva invitación MFA en tu correo verificado. "
        + "Si no solicitaste el restablecimiento, contacta inmediatamente a Seguridad.", false);
      mailSender.send(mensaje);
    } catch (MessagingException e) {
      throw new MailException("No se pudo preparar el aviso de restablecimiento MFA.", e) {};
    }
  }

  /** Aviso de seguridad sin OTP ni datos de recuperación. */
  public void enviarAvisoMfaFinanciero(String destinatario, String evento) {
    try {
      MimeMessage mensaje = mailSender.createMimeMessage();
      MimeMessageHelper helper = new MimeMessageHelper(mensaje, false, "UTF-8");
      helper.setFrom(remitente);
      helper.setTo(destinatario);
      helper.setSubject("Aviso de seguridad financiera - MONOLITHE");
      helper.setText("MONOLITHE: Se registró el evento de seguridad financiera: "
        + evento + ". Si usted no lo realizó, contacte inmediatamente a Seguridad."
        + " Nunca compartimos contraseñas, claves TOTP ni códigos de recuperación.", false);
      mailSender.send(mensaje);
    } catch (MessagingException e) {
      throw new MailException("No se pudo preparar el aviso de seguridad financiera.", e) {};
    }
  }

  /** Desafío separado de la contraseña; solo a correo corporativo ya verificado. */
  public void enviarCodigoMfaComercial(String destinatario,String codigo,String accion,String proyectoNombre) {
    try {
      MimeMessage mensaje=mailSender.createMimeMessage();
      MimeMessageHelper helper=new MimeMessageHelper(mensaje,true,"UTF-8");
      helper.setFrom(remitente);helper.setTo(destinatario);
      helper.setSubject("Código de confirmación comercial | SIGI MONOLITHE");
      String operacion=switch(accion){
        case "MATRIZ","TARIFA" -> "Actualizar tarifas comerciales";
        case "DISPONIBILIDAD" -> "Actualizar disponibilidad comercial";
        case "IMPORTACION" -> "Confirmar importación inicial";
        case "PUBLICACION" -> "Publicar configuración inicial";
        case "ETAPAS" -> "Modificar etapas comerciales";
        case "ASESOR_POLITICA" -> "Modificar política económica de asesores";
        case "ASESOR_LABORAL" -> "Registrar condiciones económicas del asesor";
        case "ASESOR_ALTA" -> "Registrar asesor externo";
        case "ASESOR_TASAS" -> "Modificar tasas del asesor";
        case "ASESOR_APROBAR" -> "Aprobar comisión";
        case "ASESOR_REGULARIZAR" -> "Regularizar comisión histórica";
        case "ASESOR_ACTIVAR" -> "Configurar activación del motor de comisiones";
        case "ASESOR_RECUPERAR" -> "Autorizar decisión de recuperación de comisión";
        case "ASESOR_JORNADA" -> "Configurar jornada del asesor";
        case "ASESOR_ASISTENCIA" -> "Registrar asistencia";
        case "ASESOR_JUSTIFICAR" -> "Evaluar o rectificar asistencia";
        case "ASESOR_BONO" -> "Autorizar bono";
        case "ASESOR_BONO_ANULAR" -> "Anular bono";
        case "ASESOR_LIQ_REVISAR" -> "Revisar preliquidación";
        case "ASESOR_LIQ_APROBAR" -> "Aprobar liquidación";
        case "ASESOR_LIQ_ANULAR" -> "Anular liquidación";
        case "ASESOR_FIN_REGISTRAR" -> "Registrar operación financiera de asesor";
        case "ASESOR_FIN_CONFIRMAR" -> "Confirmar operación financiera de asesor";
        case "ASESOR_FIN_RECHAZAR" -> "Rechazar operación financiera de asesor";
        case "ASESOR_SEDE" -> "Configurar sede de asistencia";
        case "ASESOR_FIN_CUENTA" -> "Autorizar cuenta para egresos";
        default -> "Confirmación comercial";
      };
      if(!codigo.matches("[0-9]{6}"))throw new IllegalArgumentException("Código inválido");
      String texto="SIGI MONOLITHE. "+operacion+". Proyecto: "+proyectoNombre+". Código: "+codigo+". Válido por 5 minutos. No compartas este código. Si no solicitaste la operación, contacta a Seguridad.";
      String html="""
        <!doctype html><html lang="es"><body style="margin:0;background:#f1f5f9;font-family:Arial,sans-serif;color:#152c45">
        <table role="presentation" width="100%%" cellspacing="0" cellpadding="0"><tr><td align="center" style="padding:28px 12px">
        <table role="presentation" width="100%%" style="max-width:520px;background:#ffffff;border:1px solid #dbe4ee;border-radius:14px;overflow:hidden" cellspacing="0" cellpadding="0">
        <tr><td style="background:#142b43;padding:24px;color:white;border-bottom:4px solid #4cbb17"><strong style="font-size:19px">SIGI MONOLITHE</strong><br><span style="font-size:12px;color:#c3d3e5">Gestión inmobiliaria · Seguridad</span></td></tr>
        <tr><td style="padding:28px"><h1 style="font-size:22px;margin:0 0 12px">Confirmación de seguridad comercial</h1>
        <p style="font-size:14px;line-height:1.6">Utiliza este código para autorizar la operación que acabas de solicitar.</p>
        <div style="text-align:center;background:#f1f5f9;border:1px solid #dbe4ee;border-radius:10px;padding:22px;margin:22px 0">
        <div style="font-size:12px;color:#466580">CÓDIGO DE CONFIRMACIÓN</div>
        <div style="font-family:monospace;font-size:34px;font-weight:bold;letter-spacing:7px;padding:14px 0">%s</div>
        <div style="font-size:13px;color:#31602d">Válido durante 5 minutos</div></div>
        <p style="font-size:14px;line-height:1.8"><strong>Operación:</strong> %s<br><strong>Proyecto:</strong> %s</p>
        <p style="font-size:13px;line-height:1.6;color:#475569;border-top:1px solid #dbe4ee;padding-top:16px">Nunca compartas este código. Si no solicitaste esta operación, contacta a Seguridad.</p>
        </td></tr><tr><td style="padding:18px;background:#f8fafc;color:#64748b;text-align:center;font-size:11px">Mensaje automático de SIGI MONOLITHE</td></tr>
        </table></td></tr></table></body></html>
        """.formatted(codigo,operacion,HtmlUtils.htmlEscape(proyectoNombre));
      helper.setText(texto,html);
      mailSender.send(mensaje);
    }catch(MessagingException e){throw new MailException("No se pudo preparar el correo comercial.",e){};}
  }

  public void enviarCodigoMfaFinanciero(String destinatario, String codigo) {
    try {
      MimeMessage mensaje = mailSender.createMimeMessage();
      MimeMessageHelper helper = new MimeMessageHelper(mensaje, false, "UTF-8");
      helper.setFrom(remitente);
      helper.setTo(destinatario);
      helper.setSubject("Verificación de seguridad financiera - MONOLITHE");
      helper.setText("MONOLITHE: Código para gestionar el autenticador de Gerencia: "
          + codigo + ". Válido por 5 minutos. Nunca comparta este código."
          + " Si no inició esta solicitud, contacte a Seguridad.", false);
      mailSender.send(mensaje);
    } catch (MessagingException e) {
      throw new MailException("No se pudo preparar el desafío de seguridad financiera.", e) {};
    }
  }

  public void enviarRecuperacionContrasena(
      String destinatario,
      String urlRecuperacion,
      long minutosExpiracion) {

    try {
      MimeMessage mensaje = mailSender.createMimeMessage();
      MimeMessageHelper helper = new MimeMessageHelper(mensaje, true, "UTF-8");

      helper.setFrom(remitente);
      helper.setTo(destinatario);
      helper.setSubject("Restablecimiento de contraseña - MONOLITHE");

      helper.setText(
          "MONOLITHE - Restablecimiento de contraseña\n\n"
              + "Abre este enlace para continuar: " + urlRecuperacion
              + "\nVálido durante " + minutosExpiracion + " minutos y de un solo uso."
              + "\nSi no solicitaste el cambio, ignora este mensaje.",
          construirCuerpoHtml(HtmlUtils.htmlEscape(urlRecuperacion), minutosExpiracion));

      mailSender.send(mensaje);

    } catch (MessagingException e) {
      log.error("Error al construir el mensaje de recuperación de contraseña");

      throw new MailException(
          "Error al preparar el correo de recuperación",
          e) {
      };
    }
  }

  public void enviarCodigoRecuperacion(
      String destinatario,
      String codigoOtp,
      long minutosExpiracion) {

    try {
      MimeMessage mensaje = mailSender.createMimeMessage();
      MimeMessageHelper helper = new MimeMessageHelper(mensaje, true, "UTF-8");

      helper.setFrom(remitente);
      helper.setTo(destinatario);
      helper.setSubject("Código de verificación - MONOLITHE");

      helper.setText(
          "MONOLITHE - Código de verificación\n\n"
              + "Tu código es: " + codigoOtp
              + "\nVálido durante " + minutosExpiracion + " minutos."
              + "\nNo compartas este código con nadie.",
          construirCuerpoOtpHtml(HtmlUtils.htmlEscape(codigoOtp), minutosExpiracion));

      mailSender.send(mensaje);

    } catch (MessagingException e) {
      log.error(
          "Error al construir el correo con código OTP de recuperación");

      throw new MailException(
          "Error al preparar el correo de verificación",
          e) {
      };
    }
  }

  /**
   * Envía credenciales temporales y accesos derivados de datos oficiales del
   * usuario.
   */
  public void enviarCredencialesTemporales(
      String destinatario, String usuarioLogin, String passwordTemporal,
      CredentialMailContext contexto, long horasExpiracion) {
    String html = construirCuerpoCredencialesTemporalesHtml(
        usuarioLogin, passwordTemporal, contexto, horasExpiracion);
    String texto = construirCredencialesTexto(usuarioLogin, passwordTemporal, contexto, horasExpiracion);
    new CredentialMailDelivery(mailSender).send(remitente, destinatario, texto, html);
  }

  private String construirCredencialesTexto(
      String login, String password, CredentialMailContext contexto, long horas) {
    String texto = "MONOLITHE - Credenciales de acceso\nUsuario: " + login
        + "\n" + contexto.tipoDocumento() + ": " + contexto.numeroDocumento()
        + "\nContraseña temporal: " + password + "\nVigencia máxima: " + horas
        + " horas. Cambia tu contraseña en el primer acceso.\n";
    if (contexto.portalAdministrativo()) texto += "Portal Administrativo: " + portalAdministrativoUrl.trim() + "\n";
    if (contexto.portalCliente()) texto += "Portal Cliente: " + portalClienteUrl.trim() + "\n";
    return texto;
  }

  public void enviarConfirmacionCambioCorreo(
      String destinatario,
      String urlConfirmacion,
      long minutosExpiracion) {
    try {
      MimeMessage mensaje = mailSender.createMimeMessage();
      MimeMessageHelper helper = new MimeMessageHelper(mensaje, true, "UTF-8");
      helper.setFrom(remitente);
      helper.setTo(destinatario);
      helper.setSubject("Confirmación de cambio de correo - MONOLITHE");
      helper.setText(
          "MONOLITHE - Confirmación de cambio de correo\n\n"
              + "Abre este enlace para confirmar: " + urlConfirmacion
              + "\nVálido durante " + minutosExpiracion + " minutos y de un solo uso."
              + "\nSi no solicitaste el cambio, ignora este mensaje.",
          construirCuerpoConfirmacionCambioCorreoHtml(HtmlUtils.htmlEscape(urlConfirmacion), minutosExpiracion));
      mailSender.send(mensaje);
    } catch (MessagingException e) {
      log.error("Error al construir el correo de confirmación de cambio de correo");
      throw new MailException("Error al preparar el correo de confirmación", e) {
      };
    }
  }

  private String construirCuerpoConfirmacionCambioCorreoHtml(
      String urlConfirmacion,
      long minutosExpiracion) {
    return """
        <!DOCTYPE html>
        <html lang="es">
        <head>
          <meta charset="UTF-8"/>
          <meta name="viewport" content="width=device-width, initial-scale=1.0"/>
        </head>
        <body style="margin:0;padding:0;background-color:#f4f6f9;font-family:'Segoe UI',Arial,sans-serif;">
          <table width="100%%" cellpadding="0" cellspacing="0" style="background-color:#f4f6f9;padding:40px 0;">
            <tr>
              <td align="center">
                <table width="560" cellpadding="0" cellspacing="0" style="background:#ffffff;border-radius:8px;box-shadow:0 2px 8px rgba(0,0,0,0.08);overflow:hidden;">
                  <tr>
                    <td style="background:#1a2e4a;padding:28px 40px;">
                      <p style="margin:0;font-size:22px;font-weight:700;color:#ffffff;letter-spacing:0.5px;">MONOLITHE</p>
                    </td>
                  </tr>
                  <tr>
                    <td style="padding:36px 40px 20px;">
                      <h1 style="margin:0 0 16px;font-size:20px;font-weight:700;color:#1a2e4a;">Confirmación de nuevo correo</h1>
                      <p style="margin:0 0 16px;font-size:15px;line-height:1.6;color:#4a5568;">Se ha solicitado registrar esta dirección de correo electrónico para su expediente laboral en MONOLITHE.</p>
                      <p style="margin:0 0 24px;font-size:15px;line-height:1.6;color:#4a5568;">Para confirmar y activar este correo, haga clic en el siguiente enlace:</p>
                      <table cellpadding="0" cellspacing="0" style="margin:0 0 24px;">
                        <tr>
                          <td style="background:#2b6cb0;border-radius:6px;">
                            <a href="%s" style="display:inline-block;padding:12px 28px;font-size:15px;font-weight:600;color:#ffffff;text-decoration:none;">Confirmar Correo Electrónico</a>
                          </td>
                        </tr>
                      </table>
                      <p style="margin:0 0 8px;font-size:13px;line-height:1.5;color:#718096;">Este enlace expirará en <strong>%d minutos</strong> y solo puede ser utilizado una vez.</p>
                      <p style="margin:0;font-size:13px;line-height:1.5;color:#718096;">Si usted no solicitó este cambio, puede ignorar este mensaje.</p>
                    </td>
                  </tr>
                  <tr>
                    <td style="background:#f8fafc;padding:20px 40px;border-top:1px solid #e2e8f0;">
                      <p style="margin:0;font-size:12px;color:#a0aec0;text-align:center;">MONOLITHE &mdash; Sistema de Gestión Integrado</p>
                    </td>
                  </tr>
                </table>
              </td>
            </tr>
          </table>
        </body>
        </html>
        """
        .formatted(urlConfirmacion, minutosExpiracion);
  }

  private String construirCuerpoHtml(
      String urlRecuperacion,
      long minutosExpiracion) {

    return """
        <!DOCTYPE html>
        <html lang="es">
        <head>
          <meta charset="UTF-8"/>
          <meta name="viewport" content="width=device-width, initial-scale=1.0"/>
        </head>

        <body style="margin:0;padding:0;background-color:#f4f6f9;font-family:'Segoe UI',Arial,sans-serif;">

          <table width="100%%" cellpadding="0" cellspacing="0"
                 style="background-color:#f4f6f9;padding:40px 0;">

            <tr>
              <td align="center">

                <table width="560" cellpadding="0" cellspacing="0"
                       style="background:#ffffff;
                              border-radius:8px;
                              box-shadow:0 2px 8px rgba(0,0,0,0.08);
                              overflow:hidden;">

                  <tr>
                    <td style="background:#1a2e4a;padding:28px 40px;">
                      <p style="margin:0;
                                font-size:22px;
                                font-weight:700;
                                color:#ffffff;
                                letter-spacing:0.5px;">
                        MONOLITHE
                      </p>
                    </td>
                  </tr>

                  <tr>
                    <td style="padding:36px 40px 20px;">

                      <h1 style="margin:0 0 16px;
                                 font-size:20px;
                                 font-weight:600;
                                 color:#1a2e4a;">
                        Solicitud de restablecimiento de contraseña
                      </h1>

                      <p style="margin:0 0 20px;
                                font-size:15px;
                                color:#4a5568;
                                line-height:1.6;">
                        Recibimos una solicitud para restablecer la contraseña
                        asociada a tu cuenta. Si fuiste tú, usa el botón
                        para continuar.
                      </p>

                      <table cellpadding="0" cellspacing="0"
                             style="margin:24px 0;">
                        <tr>
                          <td style="border-radius:6px;background:#2563eb;">

                            <a href="%s"
                               style="display:inline-block;
                                      padding:13px 32px;
                                      font-size:15px;
                                      font-weight:600;
                                      color:#ffffff;
                                      text-decoration:none;
                                      border-radius:6px;">
                              Restablecer contraseña
                            </a>

                          </td>
                        </tr>
                      </table>

                      <p style="margin:0 0 12px;
                                font-size:14px;
                                color:#718096;
                                line-height:1.6;">
                        Este enlace expirará en %d minutos y solo puede
                        utilizarse una vez.
                      </p>

                      <p style="margin:0;
                                font-size:14px;
                                color:#718096;
                                line-height:1.6;">
                        Si no solicitaste este cambio, puedes ignorar este
                        correo de forma segura. Tu contraseña permanecerá
                        sin cambios.
                      </p>

                    </td>
                  </tr>

                  <tr>
                    <td style="background:#f8fafc;
                               padding:20px 40px;
                               border-top:1px solid #e2e8f0;">

                      <p style="margin:0;
                                font-size:12px;
                                color:#a0aec0;
                                text-align:center;">
                        MONOLITHE &mdash; Sistema de Gestión Integrado
                      </p>

                    </td>
                  </tr>

                </table>

              </td>
            </tr>

          </table>

        </body>
        </html>
        """
        .formatted(urlRecuperacion, minutosExpiracion);
  }

  private String construirCuerpoOtpHtml(
      String codigoOtp,
      long minutosExpiracion) {

    return """
        <!DOCTYPE html>
        <html lang="es">
        <head>
          <meta charset="UTF-8"/>
          <meta name="viewport"
                content="width=device-width, initial-scale=1.0"/>
        </head>

        <body style="margin:0;
                     padding:0;
                     background-color:#f4f6f9;
                     font-family:'Segoe UI',Arial,sans-serif;">

          <table width="100%%"
                 cellpadding="0"
                 cellspacing="0"
                 style="background-color:#f4f6f9;padding:40px 0;">

            <tr>
              <td align="center">

                <table width="560"
                       cellpadding="0"
                       cellspacing="0"
                       style="background:#ffffff;
                              border-radius:8px;
                              box-shadow:0 2px 8px rgba(0,0,0,0.08);
                              overflow:hidden;">

                  <tr>
                    <td style="background:#1a2e4a;padding:28px 40px;">
                      <p style="margin:0;
                                font-size:22px;
                                font-weight:700;
                                color:#ffffff;
                                letter-spacing:0.5px;">
                        MONOLITHE
                      </p>
                    </td>
                  </tr>

                  <tr>
                    <td style="padding:36px 40px 28px;">

                      <h1 style="margin:0 0 16px;
                                 font-size:20px;
                                 font-weight:600;
                                 color:#1a2e4a;">
                        Verifica el cambio de contraseña
                      </h1>

                      <p style="margin:0 0 24px;
                                font-size:15px;
                                color:#4a5568;
                                line-height:1.6;">
                        Ingresa el siguiente código para confirmar
                        el restablecimiento de tu contraseña:
                      </p>

                      <div style="margin:24px 0;
                                  padding:18px;
                                  background:#f8fafc;
                                  border:1px solid #e2e8f0;
                                  border-radius:8px;
                                  text-align:center;">

                        <span style="font-size:32px;
                                     font-weight:700;
                                     letter-spacing:8px;
                                     color:#1a2e4a;">
                          %s
                        </span>

                      </div>

                      <p style="margin:0 0 12px;
                                font-size:14px;
                                color:#718096;
                                line-height:1.6;">
                        Este código expirará en %d minutos.
                      </p>

                      <p style="margin:0;
                                font-size:14px;
                                color:#718096;
                                line-height:1.6;">
                        Si no solicitaste este cambio, no compartas
                        este código con nadie.
                      </p>

                    </td>
                  </tr>

                  <tr>
                    <td style="background:#f8fafc;
                               padding:20px 40px;
                               border-top:1px solid #e2e8f0;">

                      <p style="margin:0;
                                font-size:12px;
                                color:#a0aec0;
                                text-align:center;">
                        MONOLITHE &mdash; Sistema de Gestión Integrado
                      </p>

                    </td>
                  </tr>

                </table>

              </td>
            </tr>

          </table>

        </body>
        </html>
        """
        .formatted(codigoOtp, minutosExpiracion);
  }

  String construirCuerpoCredencialesTemporalesHtml(
      String usuarioLogin,
      String passwordTemporal,
      CredentialMailContext contexto,
      long horasExpiracion) {

    return """
        <!DOCTYPE html>
        <html lang="es">
        <head>
          <meta charset="UTF-8"/>
          <meta name="viewport"
                content="width=device-width, initial-scale=1.0"/>
        </head>

        <body style="margin:0;
                     padding:0;
                     background-color:#f4f6f9;
                     font-family:'Segoe UI',Arial,sans-serif;">

          <table width="100%%"
                 cellpadding="0"
                 cellspacing="0"
                 style="background-color:#f4f6f9;padding:40px 0;">

            <tr>
              <td align="center">

                <table width="560"
                       cellpadding="0"
                       cellspacing="0"
                       style="max-width:560px;
                              width:100%%;
                              background:#ffffff;
                              border-radius:8px;
                              box-shadow:0 2px 8px rgba(0,0,0,0.08);
                              overflow:hidden;">

                  <!-- ENCABEZADO -->
                  <tr>
                    <td style="background:#1a2e4a;padding:28px 40px;">
                      <p style="margin:0;
                                font-size:22px;
                                font-weight:700;
                                color:#ffffff;
                                letter-spacing:0.5px;">
                        MONOLITHE
                      </p>
                    </td>
                  </tr>

                  <!-- CONTENIDO -->
                  <tr>
                    <td style="padding:36px 40px 28px;">

                      <h1 style="margin:0 0 16px;
                                 font-size:20px;
                                 font-weight:600;
                                 color:#1a2e4a;">
                        Bienvenido al Sistema de Gestión MONOLITHE
                      </h1>

                      <p style="margin:0 0 24px;
                                font-size:15px;
                                color:#4a5568;
                                line-height:1.6;">
                        Se ha habilitado tu cuenta de acceso al sistema
                        MONOLITHE. Utiliza las siguientes credenciales
                        para iniciar sesión por primera vez.
                      </p>

                      <!-- CUADRICULA DE ACCESO -->
                      <div style="margin:24px 0;
                                  padding:20px;
                                  background:#f8fafc;
                                  border:1px solid #e2e8f0;
                                  border-radius:8px;">

                        <!-- USUARIO -->
                        <p style="margin:0 0 10px;
                                  font-size:14px;
                                  color:#718096;">
                          Usuario
                        </p>

                        <p style="margin:0 0 22px;
                                  font-size:17px;
                                  font-weight:700;
                                  color:#1a2e4a;">
                          %s
                        </p>
                        <p style="margin:0 0 22px;font-size:14px;color:#1a2e4a;">
                          %s: %s
                        </p>

                        <!-- DIVISOR -->
                        <div style="height:1px;
                                    background:#e2e8f0;
                                    margin:0 0 20px;">
                        </div>

                        <!-- CONTRASEÑA TEMPORAL -->
                        <p style="margin:0 0 10px;
                                  font-size:14px;
                                  color:#718096;">
                          Contraseña temporal
                        </p>

                        <p style="margin:0 0 22px;
                                  font-family:monospace;
                                  font-size:17px;
                                  font-weight:700;
                                  color:#1a2e4a;
                                  line-height:1.6;
                                  overflow-wrap:anywhere;
                                  word-break:break-word;">
                          %s
                        </p>

                        <!-- DIVISOR -->
                        <div style="height:1px;
                                    background:#e2e8f0;
                                    margin:0 0 20px;">
                        </div>

                        <!-- PORTAL DE ACCESO -->
                        <p style="margin:0 0 12px;
                                  font-size:14px;
                                  color:#718096;">
                          Link del portal de inicio
                        </p>

                        %s

                      </div>

                      <!-- VIGENCIA -->
                      <p style="margin:0 0 12px;
                                font-size:14px;
                                color:#718096;
                                line-height:1.6;">
                        Esta contraseña temporal tendrá una vigencia
                        máxima de <strong>%d horas</strong>.
                      </p>

                      <!-- CAMBIO OBLIGATORIO -->
                      <p style="margin:0 0 12px;
                                font-size:14px;
                                color:#718096;
                                line-height:1.6;">
                        Al iniciar sesión por primera vez, el sistema
                        te solicitará crear una nueva contraseña personal
                        antes de permitir el acceso a MONOLITHE.
                      </p>

                      <!-- SEGURIDAD -->
                      <p style="margin:0;
                                font-size:14px;
                                color:#718096;
                                line-height:1.6;">
                        No compartas estas credenciales con otras personas.
                      </p>

                    </td>
                  </tr>

                  <!-- PIE DE CORREO -->
                  <tr>
                    <td style="background:#f8fafc;
                               padding:20px 40px;
                               border-top:1px solid #e2e8f0;">

                      <p style="margin:0;
                                font-size:12px;
                                color:#a0aec0;
                                text-align:center;">
                        MONOLITHE &mdash; Sistema de Gestión Integrado
                      </p>

                    </td>
                  </tr>

                </table>
              </td>
            </tr>
          </table>

        </body>
        </html>
        """
        .formatted(
            HtmlUtils.htmlEscape(usuarioLogin),
            HtmlUtils.htmlEscape(contexto.tipoDocumento()),
            HtmlUtils.htmlEscape(contexto.numeroDocumento()),
            HtmlUtils.htmlEscape(passwordTemporal),
            construirBotonesAcceso(contexto),
            horasExpiracion);
  }

  private String construirBotonesAcceso(CredentialMailContext contexto) {
    StringBuilder botones = new StringBuilder(
        "<table role=\"presentation\" cellpadding=\"0\" cellspacing=\"0\" style=\"margin:28px auto 0\"><tr><td align=\"center\">");
    if (contexto.portalAdministrativo())
      botones.append(construirBotonAcceso("Portal Administrativo", portalAdministrativoUrl));
    if (contexto.portalCliente())
      botones.append(construirBotonAcceso("Portal Cliente", portalClienteUrl));
    return botones.append("</td></tr></table>").toString();
  }

  private String construirBotonAcceso(String etiqueta, String url) {
    String href = escaparUrlPortal(url);
    return "<a href=\"%s\" style=\"display:inline-block;margin:6px;padding:13px 22px;background:#1a2e4a;border-radius:6px;color:#ffffff;text-decoration:none;font-size:14px;font-weight:600\">%s</a>"
        .formatted(href, HtmlUtils.htmlEscape(etiqueta));
  }

  private String escaparUrlPortal(String url) {
    URI uri;
    try { uri = URI.create(url == null ? "" : url.trim()); }
    catch (IllegalArgumentException ex) { throw new CredentialMailException("La URL del portal para el correo de credenciales no es válida. Revisa la configuración del servicio.", ex); }
    boolean esquemaPermitido = Set.of("https", "http").contains(uri.getScheme() == null
        ? ""
        : uri.getScheme().toLowerCase(Locale.ROOT));
    if (!uri.isAbsolute() || uri.getHost() == null || !esquemaPermitido
        || uri.getRawQuery() != null || uri.getRawFragment() != null || uri.getUserInfo() != null) {
      throw new CredentialMailException("La URL del portal para el correo de credenciales no es válida. Revisa la configuración del servicio.", null);
    }
    return HtmlUtils.htmlEscape(uri.toASCIIString());
  }
}
