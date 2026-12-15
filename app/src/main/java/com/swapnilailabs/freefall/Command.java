package com.swapnilailabs.freefall;
import java.util.Locale;
final class Command {
    enum Kind { OPEN, TAP, TYPE, UP, DOWN, BACK, HOME, INSPECT }
    final Kind kind; final String argument;
    private Command(Kind kind, String argument) { this.kind=kind; this.argument=argument; }
    static Command parse(String raw) {
        if(raw==null) throw new IllegalArgumentException("Enter a command.");
        String s=raw.trim(), l=s.toLowerCase(Locale.ROOT);
        if(s.length()>300) throw new IllegalArgumentException("Command too long.");
        switch(l) {
            case "scroll up": return new Command(Kind.UP, "");
            case "scroll down": return new Command(Kind.DOWN, "");
            case "go back": case "back": return new Command(Kind.BACK, "");
            case "go home": case "home": return new Command(Kind.HOME, "");
            case "inspect screen": return new Command(Kind.INSPECT, "");
        }
        for(String prefix: new String[]{"open ","tap ","type "}) {
            if(l.startsWith(prefix) && s.length()>prefix.length()) {
                String arg=s.substring(prefix.length()).trim();
                if(arg.isEmpty()) break;
                Kind k=prefix.equals("open ")?Kind.OPEN:prefix.equals("tap ")?Kind.TAP:Kind.TYPE;
                return new Command(k,arg);
            }
        }
        throw new IllegalArgumentException("Use open, tap, type, scroll up/down, back, home or inspect screen.");
    }
    boolean isScreenBound(){return kind==Kind.TAP || kind==Kind.TYPE || kind==Kind.UP || kind==Kind.DOWN || kind==Kind.INSPECT;}
    String description(){return kind.name()+ (argument.isEmpty()?"":": "+argument);}
}
