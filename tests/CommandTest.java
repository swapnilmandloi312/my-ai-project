package com.swapnilailabs.freefall;
public class CommandTest {
    static int tests=0;
    static void eq(String input,Command.Kind k,String arg){Command c=Command.parse(input);if(c.kind!=k||!c.argument.equals(arg))throw new AssertionError(input);tests++;}
    static void reject(String s){try{Command.parse(s);throw new AssertionError("Accepted invalid: "+s);}catch(IllegalArgumentException expected){tests++;}}
    public static void main(String[] args){eq("open Chrome",Command.Kind.OPEN,"Chrome");eq(" TAP Search ",Command.Kind.TAP,"Search");eq("type Hello World",Command.Kind.TYPE,"Hello World");eq("scroll up",Command.Kind.UP,"");eq("scroll down",Command.Kind.DOWN,"");eq("go back",Command.Kind.BACK,"");eq("home",Command.Kind.HOME,"");eq("inspect screen",Command.Kind.INSPECT,"");reject("send message");reject("open");reject("tap ");reject("");reject(null);reject("type "+"a".repeat(300));if(!Command.parse("tap Search").isScreenBound()||Command.parse("open Chrome").isScreenBound())throw new AssertionError("binding");tests+=2;System.out.println(tests+" command parser checks passed");}
}
