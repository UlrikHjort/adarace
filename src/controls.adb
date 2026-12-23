--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
with Ada.Characters.Handling;

package body Controls is

   use type Wheel.Button;

   type Key_Map is array (Action) of Natural;
   --  A button's position in Wheel.Button, -1 none
   type Button_Map is array (Action) of Integer range -1 .. Wheel.Button'Pos (Wheel.Button'Last);

   function Ch (C : Character) return Natural is (Character'Pos (C));
   function Bt (B : Wheel.Button) return Integer is (Wheel.Button'Pos (B));

   Factory_Keys : constant Key_Map :=
     (Steer_Left => 16#FF51#, Throttle => 16#FF52#, Steer_Right => 16#FF53#, Brake => 16#FF54#,
      Handbrake => Ch (' '), Shift_Up => Ch ('a'), Shift_Down => Ch ('z'), Reverse_Gear => Ch ('x'),
      Rewind => 16#FF08#, Reset => Ch ('r'), Camera => Ch ('c'), Look_Back => Ch ('w'),
      Look_Left => Ch ('q'), Look_Right => Ch ('e'), Mirror => Ch ('v'), Ghost => Ch ('g'),
      Panels => Ch ('h'), Driving_Line => Ch ('l'), Voice => Ch ('b'), Mark => Ch ('m'));

   Factory_Buttons : constant Button_Map :=
     (Rewind => Bt (Wheel.Pad_Up), Reset => Bt (Wheel.Square), Camera => Bt (Wheel.Triangle),
      Look_Back => Bt (Wheel.R3), Mirror => Bt (Wheel.Share), Mark => Bt (Wheel.Pad_Down),
      others => -1);

   Keys : Key_Map := Factory_Keys;
   Buttons : Button_Map := Factory_Buttons;

   function Title (A : Action) return String is
     (case A is
         when Steer_Left => "Steer left",
         when Steer_Right => "Steer right",
         when Throttle => "Throttle",
         when Brake => "Brake",
         when Handbrake => "Handbrake",
         when Shift_Up => "Shift up",
         when Shift_Down => "Shift down",
         when Reverse_Gear => "Reverse (automatic)",
         when Rewind => "Rewind ten seconds",
         when Reset => "Back on the track",
         when Camera => "Camera",
         when Look_Back => "Look back",
         when Look_Left => "Look left",
         when Look_Right => "Look right",
         when Mirror => "Mirror",
         when Ghost => "Ghost",
         when Panels => "Panels",
         when Driving_Line => "Driving line",
         when Voice => "Co-driver's voice",
         when Mark => "Mark a moment");

   function Key_Of (A : Action) return Natural is (Keys (A));

   function Key_Name (Key : Natural) return String is
     (case Key is
         when 32 => "Space",
         when 33 .. 126 => (1 => Ada.Characters.Handling.To_Upper (Character'Val (Key))),
         when 16#FF08# => "Backspace",
         when 16#FF09# => "Tab",
         when 16#FF50# => "Home",
         when 16#FF51# => "Left",
         when 16#FF52# => "Up",
         when 16#FF53# => "Right",
         when 16#FF54# => "Down",
         when 16#FF55# => "Page up",
         when 16#FF56# => "Page down",
         when 16#FF57# => "End",
         when 16#FF63# => "Insert",
         when 16#FFFF# => "Delete",
         when 16#FFE1# => "Left shift",
         when 16#FFE2# => "Right shift",
         when 16#FFE3# => "Left ctrl",
         when 16#FFE4# => "Right ctrl",
         when 16#FFE9# => "Alt",
         when 16#FFB0# .. 16#FFB9# => "Keypad " & Character'Val (48 + Key - 16#FFB0#),
         when others => "Key" & Key'Image);

   procedure Find_Key (Key : Natural; A : out Action; Found : out Boolean) is
   begin
      A := Action'First;
      Found := False;
      for X in Action loop
         if Keys (X) = Plain (Key) then
            A := X;
            Found := True;
            return;
         end if;
      end loop;
   end Find_Key;

   function Key_Free (Key : Natural) return Boolean is
     (Key > 0
      and then Plain (Key) not in 16#FF0D# | 16#FF8D# | 16#FF1B#     --  Enter, Esc
                                | 16#FFBE# .. 16#FFC9#               --  F1 .. F12
                                | 16#FFAB# | 16#FFAD#                --  keypad + -
      and then Plain (Key) not in Ch ('+') | Ch ('-') | Ch ('[') | Ch (']') | Ch ('p'));

   procedure Set_Key (A : Action; Key : Natural) is
      Old : constant Natural := Keys (A);
   begin
      if not Key_Free (Key) then
         return;
      end if;
      for X in Action loop
         if X /= A and then Keys (X) = Plain (Key) then
            Keys (X) := Old;
         end if;
      end loop;
      Keys (A) := Plain (Key);
   end Set_Key;

   function Button_Free (B : Wheel.Button) return Boolean is
     (B not in Wheel.Cross | Wheel.Enter | Wheel.Options | Wheel.PS | Wheel.L3
             | Wheel.Paddle_Left | Wheel.Paddle_Right
             | Wheel.Plus | Wheel.Minus | Wheel.Dial_Left | Wheel.Dial_Right);

   function Has (A : Action; B : Wheel.Button) return Boolean is (Buttons (A) = Bt (B));

   function Button_Name (A : Action) return String is
     (if Buttons (A) < 0 then "-"
      else (case Wheel.Button'Val (Buttons (A)) is
               when Wheel.Square => "Square / left stick",
               when Wheel.Circle => "Circle / B",
               when Wheel.Triangle => "Triangle / Y",
               when Wheel.Share => "Share / Back",
               when Wheel.R3 => "R3",
               when Wheel.R2 => "R2",
               when Wheel.L2 => "L2",
               when Wheel.Pad_Up => "D-pad up",
               when Wheel.Pad_Down => "D-pad down",
               when Wheel.Pad_Left => "D-pad left",
               when Wheel.Pad_Right => "D-pad right",
               when others => Wheel.Button'Image (Wheel.Button'Val (Buttons (A)))));

   procedure Find_Button (B : Wheel.Button; A : out Action; Found : out Boolean) is
   begin
      A := Action'First;
      Found := False;
      for X in Action loop
         if Has (X, B) then
            A := X;
            Found := True;
            return;
         end if;
      end loop;
   end Find_Button;

   procedure Set_Button (A : Action; B : Wheel.Button) is
      Old : constant Integer := Buttons (A);
   begin
      if not Has_Button (A) or else not Button_Free (B) then
         return;
      end if;
      for X in Action loop
         if X /= A and then Has (X, B) then
            Buttons (X) := Old;
         end if;
      end loop;
      Buttons (A) := Bt (B);
   end Set_Button;

   procedure Defaults is
   begin
      Keys := Factory_Keys;
      Buttons := Factory_Buttons;
      Dead_Zone := 10;
      Fineness := 55;
      Wheel_Gain := 100;
      Key_Speed := 100;
   end Defaults;

   procedure Write (Item : not null access procedure (Name : String; V : Integer)) is
   begin
      for A in Action loop
         Item ("key_" & A'Image, Keys (A));
         if Has_Button (A) then
            Item ("button_" & A'Image, Buttons (A));
         end if;
      end loop;
      Item ("dead_zone", Dead_Zone);
      Item ("fineness", Fineness);
      Item ("wheel_gain", Wheel_Gain);
      Item ("key_speed", Key_Speed);
   end Write;

   procedure Read (Name : String; V : Integer) is
      function Within (Lo, Hi : Integer) return Integer is
        (Integer'Max (Lo, Integer'Min (Hi, V)));
   begin
      if Name = "dead_zone" then
         Dead_Zone := Within (0, 30);
      elsif Name = "fineness" then
         Fineness := Within (0, 100);
      elsif Name = "wheel_gain" then
         Wheel_Gain := Within (50, 200);
      elsif Name = "key_speed" then
         Key_Speed := Within (50, 200);
      else
         for A in Action loop
            if Name = "key_" & A'Image and then V > 0 and then Key_Free (V) then
               Set_Key (A, V);
            elsif Name = "button_" & A'Image and then Has_Button (A) then
               if V = -1 then
                  Buttons (A) := -1;
               elsif V in 0 .. Bt (Wheel.Button'Last) then
                  Set_Button (A, Wheel.Button'Val (V));
               end if;
            end if;
         end loop;
      end if;
   end Read;

end Controls;
