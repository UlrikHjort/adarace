--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
with Ada.Directories;
with Ada.Real_Time;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.OS_Lib;
with Interfaces;
with Interfaces.C;
with System;

with Controls;

package body Gamepad is

   use Interfaces;
   use type Interfaces.C.int;
   use type Interfaces.C.long;
   use type Interfaces.C.unsigned_long;
   use type Interfaces.C.size_t;

   type Event is record
      Sec, Usec : Interfaces.C.long;
      Kind      : Unsigned_16;
      Code      : Unsigned_16;
      Value     : Integer_32;
   end record
     with Convention => C;
   for Event'Size use 24 * 8;
   type Event_Array is array (1 .. 64) of Event with Convention => C;

   --  struct ff_effect for a rumble: the two motors' strengths at 16 and 18
   type Rest_Array is array (1 .. 14) of Unsigned_16;
   type Rumble_Effect is record
      Kind       : Unsigned_16 := 16#50#;   --  FF_RUMBLE
      Id         : Integer_16 := -1;
      Direction  : Unsigned_16 := 0;
      Trig_Button, Trig_Interval : Unsigned_16 := 0;
      Length, Delay_Ms : Unsigned_16 := 0;
      Pad        : Unsigned_16 := 0;
      Strong, Weak : Unsigned_16 := 0;
      Rest       : Rest_Array := (others => 0);
   end record
     with Convention => C;
   for Rumble_Effect'Size use 48 * 8;

   EV_KEY : constant := 1;
   EV_ABS : constant := 3;
   EV_FF  : constant := 16#15#;
   EVIOCSFF  : constant := 16#4030_4580#;
   EVIOCGABS : constant := 16#8018_4540#;
   EVIOCGNAME_64 : constant := 16#8040_4506#;
   O_RDWR     : constant := 2;
   O_NONBLOCK : constant := 8#4000#;

   function C_Open (Path : Interfaces.C.char_array; Flags : Interfaces.C.int)
     return Interfaces.C.int with Import, Convention => C, External_Name => "open";
   function C_Close (Fd : Interfaces.C.int) return Interfaces.C.int
     with Import, Convention => C, External_Name => "close";
   function C_Read (Fd : Interfaces.C.int; Buf : System.Address; N : Interfaces.C.size_t)
     return Interfaces.C.long with Import, Convention => C, External_Name => "read";
   function C_Write (Fd : Interfaces.C.int; Buf : System.Address; N : Interfaces.C.size_t)
     return Interfaces.C.long with Import, Convention => C, External_Name => "write";
   function C_Ioctl (Fd : Interfaces.C.int; Request : Interfaces.C.unsigned_long;
                     Arg : System.Address) return Interfaces.C.int
     with Import, Convention => C, External_Name => "ioctl";

   Fd : Interfaces.C.int := -1;
   Current : Input;
   Its_Name : Ada.Strings.Unbounded.Unbounded_String;
   Pressed : array (Wheel.Button) of Boolean := (others => False);
   Queue : array (1 .. 32) of Wheel.Button;
   Queued, Taken : Natural := 0;
   Last_Look : Ada.Real_Time.Time := Ada.Real_Time.Time_First;
   Effect : Rumble_Effect;
   Uploaded : Boolean := False;
   Sent_Strong, Sent_Weak : Unsigned_16 := 0;

   --  The axes: left stick across, the two triggers
   Stick_Lo, Stick_Hi : Float := -32768.0;
   LT_Lo, LT_Hi, RT_Lo, RT_Hi : Float := 0.0;
   --  A trigger counts only once it has been seen at rest, at its lowest:
   --  some joysticks call themselves controllers and have axes that rest in
   --  the middle, which would be a trigger held half down all the time
   LT_Armed, RT_Armed : Boolean := False;

   function At_Rest (Raw, Low, High : Float) return Boolean is
     (Raw <= Low + 0.05 * (High - Low));

   function Shape (Raw, Low, High : Float) return Float is
      Mid : constant Float := (Low + High) / 2.0;
      Half : constant Float := Float'Max (1.0, (High - Low) / 2.0);
      V : constant Float := Float'Max (-1.0, Float'Min (1.0, (Raw - Mid) / Half));
      Dead : constant Float := Float (Controls.Dead_Zone) / 100.0;
      Fine : constant Float := Float (Controls.Fineness) / 100.0;
      A : constant Float := Float'Max (0.0, (abs V - Dead) / (1.0 - Dead));
      --  Finer near the middle, all of it at the end
      C : constant Float := (1.0 - Fine) * A + Fine * A * A;
   begin
      return (if V < 0.0 then -C else C);
   end Shape;

   function Trigger (Raw, Low, High : Float) return Float is
     (Float'Max (0.0, Float'Min (1.0, ((Raw - Low) / Float'Max (1.0, High - Low) - 0.02) / 0.96)));

   procedure Close is
      R : Interfaces.C.int;
   begin
      if Fd >= 0 then
         R := C_Close (Fd);
         pragma Unreferenced (R);
      end if;
      Fd := -1;
      Uploaded := False;
      LT_Armed := False;
      RT_Armed := False;
      Current := (others => <>);
      Pressed := (others => False);
   end Close;

   procedure Range_Of (Code : Natural; Lo, Hi : out Float; Now : out Float) is
      Info : array (1 .. 6) of Integer_32 := (others => 0);
   begin
      Lo := 0.0;
      Hi := 255.0;
      Now := 0.0;
      if C_Ioctl (Fd, Interfaces.C.unsigned_long (EVIOCGABS) + Interfaces.C.unsigned_long (Code),
                  Info'Address) = 0
      then
         Lo := Float (Info (2));
         Hi := Float (Info (3));
         Now := Float (Info (1));
      end if;
   end Range_Of;

   function Try (Path : String) return Boolean is
      Raw : Interfaces.C.char_array (1 .. 64) := (others => Interfaces.C.nul);
   begin
      Fd := C_Open (Interfaces.C.To_C (Path), O_RDWR + O_NONBLOCK);
      if Fd < 0 then
         return False;
      end if;
      if C_Ioctl (Fd, EVIOCGNAME_64, Raw'Address) < 0 then
         Close;
         return False;
      end if;
      declare
         N : constant String := Interfaces.C.To_Ada (Raw);
         function Has (S : String) return Boolean is (Ada.Strings.Fixed.Index (N, S) > 0);
      begin
         --  A pad, not the wheel (which has its own package)
         if Has ("Wheel") or else Has ("Driving Force")
           or else not (Has ("X-Box") or else Has ("Xbox") or else Has ("XBOX")
                        or else Has ("pad") or else Has ("Pad") or else Has ("Controller"))
         then
            Close;
            return False;
         end if;
         Its_Name := Ada.Strings.Unbounded.To_Unbounded_String (N);
         Ada.Text_IO.Put_Line ("Controller: " & N);
      end;
      declare
         Now : Float;
      begin
         Range_Of (0, Stick_Lo, Stick_Hi, Now);
         Current.Steer := Shape (Now, Stick_Lo, Stick_Hi);
         Range_Of (2, LT_Lo, LT_Hi, Now);
         LT_Armed := At_Rest (Now, LT_Lo, LT_Hi);
         Current.Brake := (if LT_Armed then Trigger (Now, LT_Lo, LT_Hi) else 0.0);
         Range_Of (5, RT_Lo, RT_Hi, Now);
         RT_Armed := At_Rest (Now, RT_Lo, RT_Hi);
         Current.Throttle := (if RT_Armed then Trigger (Now, RT_Lo, RT_Hi) else 0.0);
      end;
      Effect.Id := -1;
      Effect.Length := 300;
      Uploaded := C_Ioctl (Fd, EVIOCSFF, Effect'Address) = 0;
      return True;
   end Try;

   procedure Open is
      use Ada.Directories;
      Dir : constant String := "/dev/input/by-id";
      S : Search_Type;
      E : Directory_Entry_Type;
   begin
      Last_Look := Ada.Real_Time.Clock;
      if not Exists (Dir) then
         return;
      end if;
      Start_Search (S, Dir, "*-event-joystick");
      while More_Entries (S) loop
         Get_Next_Entry (S, E);
         exit when Try (Full_Name (E));
      end loop;
      End_Search (S);
   exception
      when others => null;
   end Open;

   procedure Set (B : Wheel.Button; Down : Boolean) is
   begin
      if Down and then not Pressed (B) and then Queued < Queue'Last then
         Queued := Queued + 1;
         Queue (Queued) := B;
      end if;
      Pressed (B) := Down;
   end Set;

   procedure Key (Code : Unsigned_16; Down : Boolean) is
      use Wheel;
   begin
      case Code is
         when 304 => Set (Cross, Down);         --  A
         when 305 => Set (Circle, Down);        --  B
         when 307 => Set (Square, Down);        --  X
         when 308 => Set (Triangle, Down);      --  Y
         when 310 => Set (Paddle_Left, Down);   --  LB
         when 311 => Set (Paddle_Right, Down);  --  RB
         when 314 => Set (Share, Down);         --  Back
         when 315 => Set (Options, Down);       --  Start
         when 316 => Set (PS, Down);            --  the Xbox button
         when 317 => Set (L3, Down);
         when 318 => Set (R3, Down);
         when others => null;
      end case;
   end Key;

   procedure Poll is
      use Ada.Real_Time;
      Buf : Event_Array;
      N : Interfaces.C.long;
   begin
      Queued := 0;
      Taken := 0;
      if Fd < 0 then
         if Last_Look /= Time_First and then Clock - Last_Look > Seconds (3) then
            Open;
         end if;
         return;
      end if;
      loop
         N := C_Read (Fd, Buf'Address, Buf'Size / 8);
         if N < 0 then
            if GNAT.OS_Lib.Errno /= 11 then
               Ada.Text_IO.Put_Line ("Controller disconnected");
               Close;
            end if;
            exit;
         elsif N = 0 then
            Close;
            exit;
         end if;
         for I in 1 .. Integer (N) / 24 loop
            declare
               E : Event renames Buf (I);
            begin
               if E.Kind = EV_ABS then
                  case E.Code is
                     when 0 => Current.Steer := Shape (Float (E.Value), Stick_Lo, Stick_Hi);
                     when 2 =>
                        LT_Armed := LT_Armed or else At_Rest (Float (E.Value), LT_Lo, LT_Hi);
                        Current.Brake := (if LT_Armed then Trigger (Float (E.Value), LT_Lo, LT_Hi) else 0.0);
                     when 5 =>
                        RT_Armed := RT_Armed or else At_Rest (Float (E.Value), RT_Lo, RT_Hi);
                        Current.Throttle := (if RT_Armed then Trigger (Float (E.Value), RT_Lo, RT_Hi) else 0.0);
                     when 16#10# =>
                        Set (Wheel.Pad_Left, E.Value < 0);
                        Set (Wheel.Pad_Right, E.Value > 0);
                     when 16#11# =>
                        Set (Wheel.Pad_Up, E.Value < 0);
                        Set (Wheel.Pad_Down, E.Value > 0);
                     when others => null;
                  end case;
               elsif E.Kind = EV_KEY then
                  Key (E.Code, E.Value /= 0);
               end if;
            end;
         end loop;
         exit when Integer (N) < Buf'Size / 8;
      end loop;
   end Poll;

   function Present return Boolean is (Fd >= 0);
   function State return Input is (if Fd >= 0 then Current else (others => <>));
   function Name return String is (Ada.Strings.Unbounded.To_String (Its_Name));

   function Next_Press (B : out Wheel.Button) return Boolean is
   begin
      if Taken >= Queued then
         B := Wheel.Cross;
         return False;
      end if;
      Taken := Taken + 1;
      B := Queue (Taken);
      return True;
   end Next_Press;

   function Held (B : Wheel.Button) return Boolean is (Fd >= 0 and then Pressed (B));

   procedure Rumble (Strong, Weak : Float) is
      S : constant Unsigned_16 := Unsigned_16 (Float'Max (0.0, Float'Min (1.0, Strong)) * 65535.0);
      W : constant Unsigned_16 := Unsigned_16 (Float'Max (0.0, Float'Min (1.0, Weak)) * 65535.0);
      E : Event;
      R : Interfaces.C.long;
   begin
      if not Uploaded then
         return;
      end if;
      --  Play it again even unchanged: each run lasts 300 ms
      if abs (Integer (S) - Integer (Sent_Strong)) > 1500
        or else abs (Integer (W) - Integer (Sent_Weak)) > 1500
      then
         Effect.Strong := S;
         Effect.Weak := W;
         if C_Ioctl (Fd, EVIOCSFF, Effect'Address) /= 0 then
            return;
         end if;
         Sent_Strong := S;
         Sent_Weak := W;
      end if;
      E := (0, 0, EV_FF, Unsigned_16 (Effect.Id), (if S = 0 and then W = 0 then 0 else 1));
      R := C_Write (Fd, E'Address, 24);
      pragma Unreferenced (R);
   end Rumble;

end Gamepad;
