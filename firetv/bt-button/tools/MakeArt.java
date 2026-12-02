import javax.imageio.ImageIO;
import java.awt.*;
import java.awt.geom.Path2D;
import java.awt.image.BufferedImage;
import java.io.File;

/** Draws the launcher banner (640x360, xhdpi = 320x180 dp) and icon (96x96, xhdpi).
 *  java tools/MakeArt.java <res dir> */
public class MakeArt {
    public static void main(String[] a) throws Exception {
        System.setProperty("java.awt.headless", "true");
        File res = new File(a[0]);
        write(banner(640, 360), new File(res, "drawable-xhdpi/banner.png"));
        write(icon(96), new File(res, "mipmap-xhdpi/ic_launcher.png"));
    }

    static BufferedImage banner(int w, int h) {
        BufferedImage img = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB);
        Graphics2D g = start(img);
        g.setPaint(new GradientPaint(0, 0, new Color(20, 46, 102), w, h, new Color(10, 18, 40)));
        g.fillRect(0, 0, w, h);
        rune(g, 150, h / 2, 170, new Color(80, 160, 255), 15f);
        g.setColor(Color.WHITE);
        g.setFont(new Font("SansSerif", Font.BOLD, 64));
        g.drawString("Bluetooth", 245, h / 2 + 22);
        g.dispose();
        return img;
    }

    static BufferedImage icon(int s) {
        BufferedImage img = new BufferedImage(s, s, BufferedImage.TYPE_INT_ARGB);
        Graphics2D g = start(img);
        g.setColor(new Color(20, 70, 160));
        g.fillOval(2, 2, s - 4, s - 4);
        rune(g, s / 2, s / 2, s * 0.56, Color.WHITE, s / 13f);
        g.dispose();
        return img;
    }

    /** The Bluetooth rune centred at (cx, cy), h tall. */
    static void rune(Graphics2D g, double cx, double cy, double h, Color c, float stroke) {
        double w = h * 0.26, top = cy - h / 2, bottom = cy + h / 2;
        Path2D p = new Path2D.Double();
        p.moveTo(cx - w, cy - h / 4);
        p.lineTo(cx + w, cy + h / 4);
        p.lineTo(cx, bottom);
        p.lineTo(cx, top);
        p.lineTo(cx + w, cy - h / 4);
        p.lineTo(cx - w, cy + h / 4);
        g.setColor(c);
        g.setStroke(new BasicStroke(stroke, BasicStroke.CAP_ROUND, BasicStroke.JOIN_ROUND));
        g.draw(p);
    }

    static Graphics2D start(BufferedImage img) {
        Graphics2D g = img.createGraphics();
        g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
        g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
        g.setRenderingHint(RenderingHints.KEY_STROKE_CONTROL, RenderingHints.VALUE_STROKE_PURE);
        return g;
    }

    static void write(BufferedImage img, File f) throws Exception {
        f.getParentFile().mkdirs();
        ImageIO.write(img, "png", f);
    }
}
